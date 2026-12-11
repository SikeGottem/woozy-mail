// Regression tests for Wave 3A performance and stability fixes: per-key Preferences observation, archive vs failed sendHeld safety, Send later re-entrancy, predrafting across filters, and async store durability.
import CoreGraphics
import Foundation
import ImageIO
import Observation
import Testing
import UniformTypeIdentifiers
@testable import WoozyMail
import WoozyMailCore

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let maren = "\(SampleMailService.freelance.id)/fernhill"

/// A MailService wrapper that delays `attachment(...)` to test Send later re-entrancy.
private final class SlowAttachmentService: MailService, @unchecked Sendable {
    let inner: SampleMailService
    var attachmentDelay: Duration = .milliseconds(80)
    private(set) var attachmentCalls = 0

    init(_ inner: SampleMailService) { self.inner = inner }
    func snapshots() -> AsyncStream<InboxSnapshot> { inner.snapshots() }
    func refreshNow() async { await inner.refreshNow() }
    func draft(threadKey: String, direction: String) async throws -> String { try await inner.draft(threadKey: threadKey, direction: direction) }
    func draft(threadKey: String, direction: String, facts: [String]) async throws -> String { try await inner.draft(threadKey: threadKey, direction: direction, facts: facts) }
    func adjustDraft(threadKey: String, draft: String, instruction: String) async throws -> String { try await inner.adjustDraft(threadKey: threadKey, draft: draft, instruction: instruction) }
    func send(_ reply: OutgoingReply) async throws { try await inner.send(reply) }
    func sendNew(_ email: OutgoingEmail) async throws { try await inner.sendNew(email) }
    func composeDraft(to: [String], subject: String, direction: String) async throws -> String { try await inner.composeDraft(to: to, subject: subject, direction: direction) }
    func contacts() async -> [MailAddress] { await inner.contacts() }
    func accounts() async -> [MailAccount] { await inner.accounts() }
    func archive(threadKey: String) async throws { try await inner.archive(threadKey: threadKey) }
    func unarchive(threadKey: String) async throws { try await inner.unarchive(threadKey: threadKey) }
    func archived() async -> [InboxRow] { await inner.archived() }
    func setStarred(threadKey: String, _ on: Bool) async throws { try await inner.setStarred(threadKey: threadKey, on) }
    func markUnread(threadKey: String) async throws { try await inner.markUnread(threadKey: threadKey) }
    func search(_ query: String, limit: Int) async throws -> [InboxRow] { try await inner.search(query, limit: limit) }
    func attachment(threadKey: String, messageID: String, attachmentID: String, name: String) async throws -> URL {
        attachmentCalls += 1
        try? await Task.sleep(for: attachmentDelay)
        return try await inner.attachment(threadKey: threadKey, messageID: messageID, attachmentID: attachmentID, name: name)
    }
    func snooze(threadKey: String, until: Date) async throws { try await inner.snooze(threadKey: threadKey, until: until) }
    func unsnooze(threadKey: String) async { await inner.unsnooze(threadKey: threadKey) }
    func setFollowUp(_ followUp: FollowUp) async throws { try await inner.setFollowUp(followUp) }
    func clearFollowUp(threadKey: String) async { await inner.clearFollowUp(threadKey: threadKey) }
    func makeTask(threadKey: String, task: NewTask) async throws -> TaskLink { try await inner.makeTask(threadKey: threadKey, task: task) }
    func undoTask(threadKey: String) async throws { try await inner.undoTask(threadKey: threadKey) }
    func completeTask(threadKey: String) async throws { try await inner.completeTask(threadKey: threadKey) }
    func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink { try await inner.addEvent(threadKey: threadKey, event: event) }
    func removeEvent(threadKey: String) async throws { try await inner.removeEvent(threadKey: threadKey) }
    func readEventPage(threadKey: String, url: URL) async throws -> BriefEvent? { try await inner.readEventPage(threadKey: threadKey, url: url) }
    func findEvent(threadKey: String) async throws -> BriefEvent? { try await inner.findEvent(threadKey: threadKey) }
    func markRead(threadKey: String) async { await inner.markRead(threadKey: threadKey) }
    func projects() async -> [String] { await inner.projects() }
    func setSenderRule(_ rule: SenderRule?, for address: String) async { await inner.setSenderRule(rule, for: address) }
    func bodyHTML(threadKey: String, messageID: String) async -> String? { await inner.bodyHTML(threadKey: threadKey, messageID: messageID) }
    func readNow(threadKey: String) async { await inner.readNow(threadKey: threadKey) }
}

@MainActor
@Suite struct Wave3AMailFixesTests {
    @Test func preferencesObservationIsPerKeyGranular() {
        let prefs = Preferences(defaults: nil)
        final class Flag: @unchecked Sendable { var hit = false }
        let changed = Flag()
        withObservationTracking {
            _ = prefs.secondLine
        } onChange: {
            changed.hit = true
        }
        // Mutating an unrelated preference must not invalidate observers of `secondLine`.
        prefs.clock = .twentyFourHour
        #expect(!changed.hit)
        // Mutating `secondLine` must invalidate its observer.
        prefs.secondLine = false
        #expect(changed.hit)
    }

    @Test func archiveAbortsWhenHeldReplyFailsToSend() async {
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let spy = SpyService(sample)
        let model = AppModel(service: spy, clock: { snapshotNow })
        model.openURL = { _ in }
        model.archiveGrace = .zero
        model.autoDraft = false
        model.sendHold = .seconds(30)
        model.apply(sample.current)

        model.open(maren)
        model.startDraft()
        model.draft.text = "Hi Maren, looks great."
        await model.sendReply()
        #expect(model.heldSends.count == 1)
        #expect(model.pane == .none && model.openKey == maren)

        // Make delivery fail when archive flushes the held reply.
        sample.sendFailure = "Mailbox rejected the reply."
        await model.archive()

        // The email must NOT be archived, and the failed draft must stay open on its email.
        #expect(spy.count("archive") == 0, "never archive an email whose held reply failed")
        #expect(!model.hiddenKeys.contains(maren))
        #expect(model.openKey == maren, "stays on the open email, never stranded on .inbox")
        #expect(model.pane == .draft, "failed reply reopened in its pane")
    }

    @Test func scheduleNewEmailBlocksReEntrantDoubleScheduleDuringAttachmentFetch() async throws {
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let slow = SlowAttachmentService(sample)
        let model = AppModel(service: slow, clock: { snapshotNow })
        model.openURL = { _ in }
        model.autoDraft = false
        model.apply(sample.current)

        model.forward(maren)
        #expect(model.compose.isOpen && !model.compose.files.isEmpty)
        model.compose.accountID = SampleMailService.freelance.id
        model.compose.to = "sam@example.com"
        model.compose.body = "Forwarding this along."
        model.openSendLater(.compose)
        let date = try #require(model.sendLaterOptions.first?.date)

        async let first = model.sendLater(at: date)
        // Re-entrant call while first is awaiting forwarded attachment fetch.
        try? await Task.sleep(for: .milliseconds(10))
        let second = await model.sendLater(at: date)
        let firstOK = await first

        #expect(firstOK)
        #expect(!second, "re-entrant Send later must be rejected")
        #expect(model.scheduled.items.count == 1, "scheduled exactly once")
        #expect(!model.scheduled.scheduling)
        #expect(!model.compose.gettingFiles)
    }

    @Test func predraftingContinuesWhenListFilterOrSearchIsActive() {
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let model = AppModel(service: sample, clock: { snapshotNow })
        model.autoDraft = false
        model.predrafting = true
        model.apply(sample.current)

        // Even under a filter/search that hides Needs you rows from `groups`, `nextToPredraft()` reads `allGroups.need`.
        model.filter = .starred
        model.listQuery = "zzzz-no-match"
        #expect(model.groups.need.isEmpty)
        #expect(model.nextToPredraft() != nil)
    }

    @Test func asyncHandledAndDraftStoresFlushDurably() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-wave3a-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let handled = HandledStore.inFolder(folder, asyncWrites: true)
        handled.save([nadia: HandledMark(messageID: "m1", markedAt: snapshotNow)])
        handled.flush()
        #expect(handled.load()[nadia]?.messageID == "m1")

        let drafts = DraftStore.inFolder(folder)
        var saved = SavedDrafts()
        saved.replies[nadia] = .init(text: "Async draft test", replyAll: true, files: [])
        await drafts.saveAsync(saved)
        #expect(drafts.load() == saved)
    }

    @Test func homePictureDownsamplesLargeImages() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-wave3a-pic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let url = folder.appendingPathComponent("big.png")
        let width = 3200, height = 2400
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try #require(ctx.makeImage())
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))

        let picture = try #require(HomePicture(url: url))
        #expect(max(picture.image.width, picture.image.height) <= HomePicture.maxDecodePixels)
    }
}
