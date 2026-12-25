// Tests AppModel's flows against SampleMailService through a counting spy: open, make task, draft then send, the done prompt, Not yet, archive, keys, the command bar, and that only sendReply sends and only markTaskDone completes.
import Foundation
import os
import Testing
@testable import WoozyMail
import WoozyMailCore

/// Forwards to a SampleMailService and counts every call that changes something.
final class SpyService: MailService, @unchecked Sendable {
    let inner: SampleMailService
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    init(_ inner: SampleMailService) { self.inner = inner }

    func count(_ name: String) -> Int { lock.withLock { counts[name, default: 0] } }
    private func bump(_ name: String) { lock.withLock { counts[name, default: 0] += 1 } }

    func snapshots() -> AsyncStream<InboxSnapshot> { inner.snapshots() }
    /// How long a refresh takes, so a slow one can be tested.
    var refreshDelay: Duration = .zero
    func refreshNow() async { bump("refresh"); if refreshDelay > .zero { try? await Task.sleep(for: refreshDelay) }; await inner.refreshNow() }
    func draft(threadKey: String, direction: String) async throws -> String { bump("draft"); return try await inner.draft(threadKey: threadKey, direction: direction) }
    func draft(threadKey: String, direction: String, facts: [String]) async throws -> String {
        bump("draft")
        return try await inner.draft(threadKey: threadKey, direction: direction, facts: facts)
    }
    func adjustDraft(threadKey: String, draft: String, instruction: String) async throws -> String {
        bump("adjust")
        return try await inner.adjustDraft(threadKey: threadKey, draft: draft, instruction: instruction)
    }
    func send(_ reply: OutgoingReply) async throws { bump("send"); try await inner.send(reply) }
    func sendNew(_ email: OutgoingEmail) async throws { bump("sendNew"); try await inner.sendNew(email) }
    func composeDraft(to: [String], subject: String, direction: String) async throws -> String {
        bump("composeDraft")
        return try await inner.composeDraft(to: to, subject: subject, direction: direction)
    }
    func accounts() async -> [MailAccount] { await inner.accounts() }
    func looseEnds() async -> LooseEndsCheck { bump("looseEnds"); return await inner.looseEnds() }
    func setLetGo(threadKey: String, messageID: String?) async throws { bump("setLetGo"); try await inner.setLetGo(threadKey: threadKey, messageID: messageID) }
    func contacts() async -> [MailAddress] { await inner.contacts() }
    func makeTask(threadKey: String, task: NewTask) async throws -> TaskLink { bump("makeTask"); return try await inner.makeTask(threadKey: threadKey, task: task) }
    func completeTask(threadKey: String) async throws { bump("completeTask"); try await inner.completeTask(threadKey: threadKey) }
    func archive(threadKey: String) async throws { bump("archive"); try await inner.archive(threadKey: threadKey) }
    func archived() async -> [InboxRow] { await inner.archived() }
    func unarchive(threadKey: String) async throws { bump("unarchive"); try await inner.unarchive(threadKey: threadKey) }
    func markRead(threadKey: String) async { bump("markRead"); await inner.markRead(threadKey: threadKey) }
    func markUnread(threadKey: String) async throws { bump("markUnread"); try await inner.markUnread(threadKey: threadKey) }
    func setStarred(threadKey: String, _ on: Bool) async throws { bump("setStarred"); try await inner.setStarred(threadKey: threadKey, on) }
    func search(_ query: String, limit: Int) async throws -> [InboxRow] { bump("search"); queries.withLock { $0.append(query) }; return try await inner.search(query, limit: limit) }
    /// Every query asked for, in order.
    let queries = OSAllocatedUnfairLock<[String]>(initialState: [])
    /// When set, a progressive search is answered by this instead of by one plain search.
    var progressive: (@Sendable (String, Int) -> AsyncThrowingStream<[InboxRow], Error>)?
    func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[InboxRow], Error> {
        if let progressive { bump("search"); queries.withLock { $0.append(query) }; return progressive(query, limit) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do { continuation.yield(try await self.search(query, limit: limit)); continuation.finish() } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func attachment(threadKey: String, messageID: String, attachmentID: String, name: String) async throws -> URL {
        bump("attachment")
        return try await inner.attachment(threadKey: threadKey, messageID: messageID, attachmentID: attachmentID, name: name)
    }
    func snooze(threadKey: String, until: Date) async throws { bump("snooze"); try await inner.snooze(threadKey: threadKey, until: until) }
    func unsnooze(threadKey: String) async { bump("unsnooze"); await inner.unsnooze(threadKey: threadKey) }
    func setFollowUp(_ followUp: FollowUp) async throws { bump("setFollowUp"); try await inner.setFollowUp(followUp) }
    func clearFollowUp(threadKey: String) async { bump("clearFollowUp"); await inner.clearFollowUp(threadKey: threadKey) }
    func projects() async -> [String] { await inner.projects() }
    func setSenderRule(_ rule: SenderRule?, for address: String) async { await inner.setSenderRule(rule, for: address) }
    /// When set, every email's HTML is this instead of the sample's.
    var everyBodyHTML: String?
    func bodyHTML(threadKey: String, messageID: String) async -> String? {
        bump("bodyHTML")
        if let everyBodyHTML { return everyBodyHTML }
        return await inner.bodyHTML(threadKey: threadKey, messageID: messageID)
    }
    func readNow(threadKey: String) async { await inner.readNow(threadKey: threadKey) }
    func undoTask(threadKey: String) async throws { bump("undoTask"); try await inner.undoTask(threadKey: threadKey) }
    func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink { bump("addEvent"); return try await inner.addEvent(threadKey: threadKey, event: event) }
    func findEvent(threadKey: String) async throws -> BriefEvent? { bump("findEvent"); return try await inner.findEvent(threadKey: threadKey) }
    func removeEvent(threadKey: String) async throws { bump("removeEvent"); try await inner.removeEvent(threadKey: threadKey) }
    func readEventPage(threadKey: String, url: URL) async throws -> BriefEvent? { bump("readEventPage"); return try await inner.readEventPage(threadKey: threadKey, url: url) }
    func labels() async -> [MailLabel] { await inner.labels() }
    func createLabel(accountID: String, name: String, colorHex: String?) async throws -> MailLabel {
        bump("createLabel")
        return try await inner.createLabel(accountID: accountID, name: name, colorHex: colorHex)
    }
    func updateLabel(accountID: String, labelID: String, name: String, colorHex: String?) async throws -> MailLabel {
        bump("updateLabel")
        return try await inner.updateLabel(accountID: accountID, labelID: labelID, name: name, colorHex: colorHex)
    }
    @discardableResult
    func modifyLabels(threadKey: String, add: [String], remove: [String]) async throws -> [String] {
        bump("modifyLabels")
        return try await inner.modifyLabels(threadKey: threadKey, add: add, remove: remove)
    }
    func threads(withLabel labelID: String, accountID: String, limit: Int) async throws -> [InboxRow] {
        bump("threadsWithLabel")
        return try await inner.threads(withLabel: labelID, accountID: accountID, limit: limit)
    }
}

@MainActor
private func makeModel(scenario: SampleMailService.Scenario = .standard, draftDelay: Duration = .zero) -> (AppModel, SpyService) {
    let sample = SampleMailService(scenario: scenario, now: snapshotNow, draftDelay: draftDelay)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow })
    model.openURL = { _ in }
    // Archive at once, so each test sees the provider call without waiting out the Undo time.
    model.archiveGrace = .zero
    // A draft is written only when a test asks for one; the automatic first draft has its own test.
    model.autoDraft = false
    model.apply(sample.current)
    return (model, spy)
}

@MainActor
private func sync(_ model: AppModel, _ spy: SpyService) { model.apply(spy.inner.current) }

/// Polls until `condition` holds, so tests never rely on fixed sleeps.
@MainActor
private func eventually(_ timeout: Duration = .seconds(6), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now.advanced(by: timeout)
    while clock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let maren = "\(SampleMailService.freelance.id)/fernhill"
private let jonah = "\(SampleMailService.personal.id)/jonah"

@MainActor
@Suite struct AppModelFlows {
    @Test func inboxMatchesThePrototype() {
        let (model, _) = makeModel()
        #expect(model.headlineText == "3 people need you.")
        #expect(model.sublineText == "2 just for reading, 14 you can ignore.")
        #expect(model.status.first?.text == "Sorted up to 2:02 pm")
        #expect(model.selectedKey == nadia, "the first row is selected")
        #expect(model.groups.bulk.count == 14)
    }

    @Test func streamDeliversSnapshots() async {
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let model = AppModel(service: sample, clock: { snapshotNow })
        model.start()
        #expect(await eventually { model.hasSnapshot })
        try? await sample.archive(threadKey: maren)
        #expect(await eventually { model.row(maren) == nil })
        model.stop()
    }

    @Test func openAndBack() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        #expect(model.screen == .email(nadia))
        #expect(model.openRow?.id == nadia)
        #expect(await eventually { spy.count("markRead") == 1 }, "opening an unread thread marks it read")
        model.escape()
        #expect(model.screen == .inbox)
        #expect(model.selectedKey == nadia)
    }

    @Test func makeTaskWithDeadline() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        await model.startTask(edit: true)
        #expect(model.pane == .task)
        #expect(model.taskForm?.title == "Send Nadia the 4 December post drafts")
        #expect(model.taskForm?.project == "Juniper Skincare")
        #expect(model.taskForm?.priority == .high)
        #expect(model.taskForm?.deadline?.date == "2026-11-27", "the due date is the brief's own deadline")
        #expect(model.taskForm?.projectOptions.contains("Fernhill") == true)
        await model.addTask()
        #expect(spy.count("makeTask") == 1)
        #expect(model.pane == .none)
        #expect(model.link(nadia)?.dueDate == "2026-11-27")
        #expect(model.toast?.text == "Added to Woozy Todo")
        sync(model, spy)
        #expect(model.row(nadia)?.link?.taskID == 101)
        #expect(!model.canMakeTask, "one task per email")
    }

    @Test func makeTaskIsOneClickWhenThereIsABrief() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        await model.startTask()
        #expect(model.pane == .none, "no form: the brief already says what the task is")
        #expect(spy.count("makeTask") == 1)
        #expect(model.link(nadia)?.title == "Send Nadia the 4 December post drafts")
        #expect(model.link(nadia)?.dueDate == "2026-11-27", "the due date is the brief's own deadline")
        #expect(model.toast?.text == "Task added, due Fri: Send Nadia the 4 December post drafts")
        #expect(model.toast?.action == "Undo")
        model.runToastAction()
        #expect(await eventually { spy.count("undoTask") == 1 })
        sync(model, spy)
        #expect(await eventually { model.link(nadia) == nil }, "Undo takes the task back out")
        #expect(model.canMakeTask)
    }

    @Test func addToCalendarWritesTheBriefsEventAndUndoTakesItBack() async {
        let (model, spy) = makeModel()
        model.open(maren)
        let row = model.openRow!
        #expect(model.event(for: row)?.title == "Fernhill site walk")
        #expect(model.event(for: row)?.time == "10:30")
        #expect(model.eventPage(for: row) == nil, "an email that states its event offers no page to read")
        await model.addToCalendar()
        #expect(spy.count("addEvent") == 1)
        #expect(model.openRow?.event?.event.place == "Marrickville centre")
        #expect(model.toast?.action == "Undo")
        await model.addToCalendar()
        #expect(spy.count("addEvent") == 1, "one event per email")
        model.runToastAction()
        #expect(await eventually { spy.count("removeEvent") == 1 })
        sync(model, spy)
        #expect(await eventually { model.openRow?.event == nil })
    }

    @Test func anEventPageIsReadOnlyOnAClickAndNeverAddsAnything() async {
        let (model, spy) = makeModel()
        let northfield = "\(SampleMailService.northfield.id)/northfield-timetable"
        model.open(northfield)
        let row = model.openRow!
        #expect(model.event(for: row) == nil)
        #expect(model.eventPage(for: row)?.site == "eventbrite.example")
        #expect(spy.count("readEventPage") == 0, "opening the email fetches nothing")
        await model.readEventPage()
        #expect(spy.count("readEventPage") == 1)
        #expect(model.event(for: model.openRow!)?.title == "Commerce welcome session")
        #expect(model.event(for: model.openRow!)?.source == SampleMailService.welcomePage)
        #expect(spy.count("addEvent") == 0, "reading the page adds nothing to the calendar")
    }

    @Test func replyDraftsAtOnceFromTheFirstDirectionAndSendsNothing() async {
        let (model, spy) = makeModel()
        model.autoDraft = true
        model.open(nadia)
        model.startDraft()
        #expect(await eventually { !model.draft.text.isEmpty })
        #expect(spy.count("draft") == 1)
        #expect(model.draft.direction == "Yes, Friday works", "the direction it assumed is shown as picked")
        #expect(model.draft.text.hasPrefix("Hi Nadia,"))
        #expect(spy.count("send") == 0, "a draft is never sent on its own")
        await model.pickDirection("Need until Monday")
        #expect(model.draft.direction == "Need until Monday")
        #expect(spy.count("draft") == 2)
    }

    @Test func noAutomaticDraftWhenNobodyIsWaiting() async {
        let (model, spy) = makeModel()
        model.autoDraft = true
        model.open("\(SampleMailService.northfield.id)/northfield-timetable")
        model.startDraft()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(spy.count("draft") == 0)
        #expect(model.draft.text.isEmpty)
    }

    @Test func aKeptReplyIsNeverOverwrittenByAnAutomaticDraft() async {
        let (model, spy) = makeModel()
        model.autoDraft = true
        model.open(nadia)
        model.startDraft()
        #expect(await eventually { !model.draft.text.isEmpty })
        model.draft.text = "My own words."
        model.closePane()
        model.startDraft()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(model.draft.text == "My own words.")
        #expect(spy.count("draft") == 1)
    }

    @Test func addToCalendarWorksOutTheEventWhenTheBriefFoundNone() async {
        let (model, spy) = makeModel()
        // No event in its words, but a due day: it goes in as an all-day entry named after the task.
        model.open(nadia)
        #expect(model.event(for: model.openRow!) == nil)
        await model.addToCalendar()
        #expect(spy.count("findEvent") == 1)
        #expect(spy.count("addEvent") == 1)
        #expect(model.openRow?.event?.event.title == "Send Nadia the 4 December post drafts")
        #expect(model.openRow?.event?.event.date == "2026-11-27")
        #expect(model.openRow?.event?.event.time == nil)

        // No date in its words, but a link to an event page: the page is read and its event added.
        let northfield = "\(SampleMailService.northfield.id)/northfield-timetable"
        model.open(northfield)
        await model.addToCalendar()
        #expect(spy.count("readEventPage") == 0, "the sample service reads the page itself")
        #expect(model.openRow?.event?.event.title == "Commerce welcome session")
        #expect(model.openRow?.event?.event.source == SampleMailService.welcomePage)
    }

    @Test func addToCalendarSaysSoWhenThereIsNoDateAtAll() async {
        let (model, spy) = makeModel()
        let kofi = "\(SampleMailService.personal.id)/kofi"
        model.open(kofi)
        await model.addToCalendar()
        #expect(spy.count("addEvent") == 0)
        #expect(model.actionError == "No day or date found in this email, so nothing was added to your calendar.")
    }

    @Test func archiveAllClearsEveryReceiptAndNewsletterAndNothingElse() async {
        let (model, spy) = makeModel()
        let before = model.groups
        #expect(before.bulk.count == 14)
        await model.archiveAllBulk()
        #expect(spy.count("archive") == 14)
        sync(model, spy)
        #expect(model.groups.bulk.isEmpty)
        #expect(model.groups.need.count == before.need.count, "mail from people is untouched")
        #expect(model.groups.fyi.count == before.fyi.count)
        #expect(model.toast?.text == "Archived 14 receipts and newsletters")
    }

    @Test func archiveAllWaitsForUndoAndUndoBringsThemAllBack() async {
        let (model, spy) = makeModel()
        model.archiveGrace = .seconds(5)
        await model.archiveAllBulk()
        #expect(model.groups.bulk.isEmpty, "they leave the list at once")
        #expect(spy.count("archive") == 0, "nothing reaches the mailbox during the Undo time")
        #expect(model.toast?.action == "Undo")
        model.runToastAction()
        #expect(model.groups.bulk.count == 14)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(spy.count("archive") == 0)
    }

    @Test func archiveAllWithASearchOnlyTakesWhatIsShown() async {
        let (model, spy) = makeModel()
        model.listQuery = "figma"
        #expect(model.groups.bulk.count == 1)
        await model.archiveAllBulk()
        #expect(spy.count("archive") == 1)
    }

    @Test func archivedMailCanBeLookedThroughSearchedAndMovedBack() async {
        let (model, spy) = makeModel()
        await model.archive(maren)
        sync(model, spy)
        model.filter = .archived
        await model.loadArchived()
        #expect(model.groups.fyi.map(\.id) == [maren])
        #expect(model.groups.need.isEmpty && model.groups.bulk.isEmpty, "the Archived list shows archived mail only")
        model.listQuery = "nadia"
        #expect(model.groups.fyi.isEmpty)
        model.listQuery = "signage"
        #expect(model.groups.fyi.map(\.id) == [maren])
        model.listQuery = ""

        model.open(maren)
        #expect(model.openRow?.thread.subject == "Signage proof v2")
        #expect(model.isArchived(maren))
        await model.archive()
        #expect(spy.count("archive") == 1, "an archived email cannot be archived again")
        await model.unarchive()
        #expect(spy.count("unarchive") == 1)
        sync(model, spy)
        #expect(!model.isArchived(maren))
        model.filter = .all
        #expect(model.groups.need.contains { $0.id == maren }, "it is back in the inbox")
    }

    @Test func aNewEmailIsSentOnlyBySendAndOnlyWhenItIsComplete() async {
        let (model, spy) = makeModel()
        model.startCompose()
        #expect(model.compose.isOpen)
        #expect(await eventually { model.compose.accountID == SampleMailService.freelance.id }, "it is sent from the first Google account unless another is picked")
        await model.compose.send()
        #expect(spy.count("sendNew") == 0)
        #expect(model.compose.error == "Add who it is going to.")
        model.compose.to = "maren@fernhillearlylearning.example, not an address"
        #expect(model.compose.blocker == "“not an address” isn't an email address.")
        model.compose.to = "Maren <maren@fernhillearlylearning.example>; nadia@juniperskincare.example"
        model.compose.subject = "Install date"
        #expect(model.compose.blocker == "Write something first.")
        model.compose.body = "Hi Maren,\n\nWhich day does the signage go up?\n\nKind Regards,\nAlex"
        #expect(model.handle(.commandReturn, typing: true))
        #expect(await eventually { spy.count("sendNew") == 1 })
        #expect(spy.inner.sentNew.first?.to == ["maren@fernhillearlylearning.example", "nadia@juniperskincare.example"])
        #expect(spy.inner.sentNew.first?.accountID == SampleMailService.freelance.id)
        #expect(await eventually { !model.compose.isOpen }, "the pane closes once it has gone")
        #expect(model.compose.isEmpty)
        #expect(model.toast?.text == "Sent to maren@fernhillearlylearning.example and 1 more")
    }

    @Test func anUnsentEmailIsKeptWhenThePaneClosesAndPeopleAreOfferedAsYouType() async {
        let (model, spy) = makeModel()
        model.startCompose()
        #expect(await eventually { !model.compose.contacts.isEmpty })
        model.compose.to = "na"
        #expect(model.compose.suggestions(for: .to).map(\.email) == ["nadia@juniperskincare.example"])
        #expect(model.compose.pickFirst(for: .to))
        #expect(model.compose.to == "nadia@juniperskincare.example, ")
        #expect(model.compose.suggestions(for: .to).isEmpty)
        model.compose.subject = "Posts"
        model.compose.line = "say the drafts are on their way"
        await model.compose.write()
        #expect(spy.count("composeDraft") == 1)
        #expect(model.compose.body.hasPrefix("Hi Nadia,"))
        #expect(model.handle(.escape, typing: true))
        #expect(!model.compose.isOpen)
        model.open(maren)
        model.startCompose()
        #expect(model.compose.subject == "Posts", "what was typed is still there")
        model.compose.discard()
        #expect(model.compose.isEmpty && !model.compose.isOpen)
        #expect(spy.count("sendNew") == 0)
    }

    @Test func makeTaskWithoutDeadlineSetsNoDate() async {
        let (model, spy) = makeModel()
        model.open(maren)
        await model.startTask(edit: true)
        #expect(model.taskForm?.deadline == nil)
        model.taskForm?.project = nil
        model.taskForm?.title = "  Check the proof  "
        await model.addTask()
        sync(model, spy)
        let link = model.row(maren)?.link
        #expect(link?.dueDate == nil)
        #expect(link?.project == nil)
        #expect(link?.title == "Check the proof")
    }

    @Test func cancelMakesNothing() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        await model.startTask(edit: true)
        model.escape()
        #expect(model.pane == .none)
        #expect(model.screen == .email(nadia), "Esc closes the pane before leaving the email")
        #expect(spy.count("makeTask") == 0)
    }

    @Test func draftThenSend() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        model.startDraft()
        #expect(model.pane == .draft)
        #expect(model.draft.text.isEmpty, "nothing is written until a direction is picked")
        #expect(spy.count("draft") == 0)
        #expect(!model.canSend)
        await model.pickDirection("Yes, Friday works")
        #expect(spy.count("draft") == 1)
        #expect(model.draft.text.hasPrefix("Hi Nadia,"))
        #expect(model.draft.direction == "Yes, Friday works")
        model.draft.text += "\nPS thanks"
        await model.sendReply()
        #expect(spy.count("send") == 1)
        #expect(model.pane == .none)
        #expect(model.donePromptKey == nil, "no linked task, so no done prompt")
        #expect(model.toast?.text == "Sent to Nadia. Remind me if no reply?")
        sync(model, spy)
        #expect(model.row(nadia)?.thread.isReplied == true)
        #expect(model.row(nadia)?.thread.messages.last?.bodyText.hasSuffix("PS thanks") == true)
        #expect(model.groups.waiting == 2)
    }

    @Test func typedLineDraftsFromTheLine() async {
        let (model, _) = makeModel()
        model.open(maren)
        model.startDraft()
        model.draft.line = "   "
        await model.writeFromLine()
        #expect(model.draft.text.isEmpty, "a blank line asks Claude for nothing")
        model.draft.line = "approve it but ask for one more proof"
        await model.writeFromLine()
        #expect(model.draft.text.contains("Approve it but ask for one more proof."))
        #expect(model.draft.direction == nil)
    }

    @Test func userCanJustType() async {
        let (model, spy) = makeModel()
        model.open(jonah)
        model.startDraft()
        model.draft.text = "Hi Jonah,\n\nThanks.\n\nCheers,\nAlex C"
        #expect(model.canSend)
        await model.sendReply()
        #expect(spy.count("send") == 1)
        #expect(spy.count("draft") == 0)
    }

    @Test func draftErrorShowsInline() async {
        let (model, spy) = makeModel()
        spy.inner.draftFailure = "Claude is signed out."
        model.open(nadia)
        model.startDraft()
        await model.pickDirection("Need until Monday")
        #expect(model.draft.error?.contains("Claude is signed out.") == true)
        #expect(!model.draft.writing)
        model.draft.text = "Hi Nadia, Monday?"
        #expect(model.canSend, "the pane stays usable by hand")
    }

    @Test func lateDraftAfterCloseIsDropped() async {
        let (model, _) = makeModel(draftDelay: .milliseconds(80))
        model.open(nadia)
        model.startDraft()
        let writing = Task { await model.pickDirection("Yes, Friday works") }
        #expect(await eventually { model.draft.writing })
        model.closePane()
        await writing.value
        #expect(model.pane == .none)
        #expect(model.draft.text.isEmpty)
        model.startDraft()
        #expect(model.draft.text.isEmpty, "a closed pane's draft never reappears")
    }

    @Test func sendFiresOnceEvenIfPressedTwice() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia,\n\nYes.\n\nCheers,\nAlex C"
        async let first: Void = model.sendReply()
        async let second: Void = model.sendReply()
        _ = await (first, second)
        #expect(spy.count("send") == 1)
    }

    @Test func escAndCloseMidSendKeepThePaneSoTheReplyCannotGoTwice() async {
        let (model, spy) = makeModel()
        spy.inner.sendDelay = .milliseconds(150)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia,\n\nYes.\n\nCheers,\nAlex C"
        let sending = Task { await model.sendReply() }
        #expect(await eventually { model.draft.sending })
        model.handle(.escape, typing: true)
        model.closePane()
        await model.run(AppModel.CommandItem(id: "back", label: "Back", hint: "Esc", action: .back, search: ""))
        model.open(maren)
        #expect(model.pane == .draft, "the pane stays up while the reply is out")
        #expect(model.screen == .email(nadia))
        #expect(model.draft.sending)
        model.startDraft()
        await model.sendReply()
        await model.archive()
        #expect(spy.count("archive") == 0)
        await sending.value
        #expect(spy.count("send") == 1)
        #expect(model.pane == .none)
        #expect(model.toast?.text == "Sent to Nadia. Remind me if no reply?")
    }

    @Test func aFailedSendIsShownOnItsOwnPane() async {
        let (model, spy) = makeModel()
        spy.inner.sendDelay = .milliseconds(80)
        spy.inner.sendFailure = "Gmail timed out."
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia,\n\nYes."
        let sending = Task { await model.sendReply() }
        #expect(await eventually { model.draft.sending })
        model.escape()
        await sending.value
        #expect(model.pane == .draft)
        #expect(model.draft.error?.contains("Gmail timed out.") == true)
        #expect(!model.draft.sending)
        model.closePane()
        #expect(model.pane == .none, "once the send has an answer the pane closes as usual")
    }

    @Test func emptyReplyNeverSends() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        model.startDraft()
        model.draft.text = "   \n  "
        await model.sendReply()
        #expect(spy.count("send") == 0)
        #expect(model.pane == .draft)
    }

    @Test func donePromptOnlyAfterReplyOnLinkedOpenTask() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        await model.startTask(edit: true)
        await model.addTask()
        sync(model, spy)
        #expect(model.donePromptKey == nil, "making a task never asks")
        model.startDraft()
        await model.pickDirection("Yes, Friday works")
        await model.sendReply()
        #expect(model.donePromptKey == nadia)
        #expect(spy.count("completeTask") == 0, "completion is never inferred from a reply")
        await model.markTaskDone()
        #expect(spy.count("completeTask") == 1)
        #expect(model.donePromptKey == nil)
        #expect(model.link(nadia)?.done == true)
        sync(model, spy)
        #expect(model.row(nadia)?.link?.done == true)
    }

    @Test func notYetLeavesTheTaskOpen() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        await model.startTask(edit: true)
        await model.addTask()
        model.startDraft()
        await model.pickDirection("Need until Monday")
        await model.sendReply()
        #expect(model.donePromptKey == nadia)
        model.notYet()
        #expect(model.donePromptKey == nil)
        #expect(spy.count("completeTask") == 0)
        sync(model, spy)
        #expect(model.row(nadia)?.link?.done == false)
        await model.markTaskDone()
        #expect(spy.count("completeTask") == 0, "Mark done does nothing once the prompt is gone")
    }

    @Test func noPromptWhenTheTaskIsAlreadyDone() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        await model.startTask(edit: true)
        await model.addTask()
        try? await spy.inner.completeTask(threadKey: nadia)
        sync(model, spy)
        model.startDraft()
        model.draft.text = "Hi Nadia, sent."
        await model.sendReply()
        #expect(model.donePromptKey == nil)
    }

    @Test func archiveRemovesTheRow() async {
        let (model, spy) = makeModel()
        model.open(maren)
        await model.archive()
        #expect(spy.count("archive") == 1)
        #expect(model.screen == .email("\(SampleMailService.personal.id)/kofi"), "the next email opens in its place")
        sync(model, spy)
        #expect(model.row(maren) == nil)
        #expect(!model.groups.main.contains { $0.id == maren })
        #expect(model.headlineText == "2 people need you.")
        #expect(model.selectedKey != maren)
    }

    @Test func searchAndFiltersOnlyNarrowTheList() async {
        let (model, spy) = makeModel()
        model.listQuery = "proof"
        #expect(model.navigable.map(\.id) == [maren], "search matches the subject")
        model.listQuery = ""
        model.filter = .unread
        #expect(model.navigable.allSatisfy { $0.thread.isUnread }, "Unread shows only unread mail")
        #expect(!model.bulkShown, "receipts stay folded under Unread")
        model.filter = .all
        model.handle(.slash, typing: false)
        #expect(model.searchFocusTick == 1)
        #expect(spy.count("archive") == 0 && spy.count("send") == 0, "narrowing the list changes no mail")
    }

    @Test func archiveHidesTheRowAtOnceAndOpeningMarksItRead() async {
        let (model, _) = makeModel()
        model.open(maren)
        #expect(model.row(maren)?.thread.isUnread == false, "shown as read before the service answers")
        model.back()
        let archive = Task { await model.archive(maren) }
        await archive.value
        #expect(!model.navigable.contains { $0.id == maren })
    }

    @Test func archiveFromInboxUsesTheSelection() async {
        let (model, spy) = makeModel()
        model.moveSelection(by: 1)
        #expect(model.selectedKey == maren)
        await model.archive()
        sync(model, spy)
        #expect(model.row(maren) == nil)
        #expect(model.selectedKey == "\(SampleMailService.personal.id)/kofi", "selection moves to the next row")
    }

    @Test func keysMoveOpenAndAct() async {
        let (model, spy) = makeModel()
        #expect(model.handle(.j, typing: false))
        #expect(model.selectedKey == maren)
        model.handle(.k, typing: false)
        model.handle(.up, typing: false)
        #expect(model.selectedKey == nadia, "stops at the top")
        #expect(!model.handle(.j, typing: true), "letters belong to a focused field")
        #expect(model.selectedKey == nadia)
        model.handle(.returnKey, typing: false)
        #expect(model.screen == .email(nadia))
        model.handle(.r, typing: false)
        #expect(model.pane == .draft)
        #expect(!model.handle(.t, typing: false), "T does nothing while a pane is open")
        model.draft.text = "Hi Nadia, yes."
        #expect(model.handle(.commandReturn, typing: true), "Command-Return sends from inside the editor")
        #expect(await eventually { spy.count("send") == 1 && model.pane == .none })
        model.handle(.escape, typing: false)
        #expect(model.screen == .inbox)
    }

    @Test func undoBringsAnArchivedEmailBack() async {
        let (model, spy) = makeModel()
        model.archiveGrace = .seconds(1)
        model.open(maren)
        await model.archive()
        #expect(!model.navigable.contains { $0.id == maren }, "hidden at once")
        #expect(model.toast?.action == "Undo")
        #expect(model.headlineText == "2 people need you.", "the headline agrees with the list during the wait")
        sync(model, spy)
        #expect(!model.navigable.contains { $0.id == maren }, "a sync during the wait doesn't bring it back")
        #expect(model.handle(.commandZ, typing: false))
        #expect(spy.count("archive") == 0, "nothing reached the provider")
        #expect(model.navigable.contains { $0.id == maren })
        #expect(model.screen == .email(maren), "it opens again, as it was")
        _ = await eventually(.milliseconds(1200)) { false }
        #expect(spy.count("archive") == 0, "the cancelled archive never runs")
        #expect(!model.handle(.commandZ, typing: false), "with nothing to undo, Command-Z belongs to text fields")
    }

    @Test func archiveGoesThroughAfterTheGrace() async {
        let (model, spy) = makeModel()
        model.archiveGrace = .milliseconds(50)
        model.open(maren)
        await model.archive()
        #expect(spy.count("archive") == 0)
        #expect(await eventually { spy.count("archive") == 1 })
    }

    @Test func eOnTheInboxNeedsTheKeyboardCursor() async {
        let (model, spy) = makeModel()
        #expect(!model.handle(.e, typing: false), "a stray E never archives the unseen top row")
        _ = await eventually(.milliseconds(50)) { false }
        #expect(spy.count("archive") == 0)
        model.handle(.j, typing: false)
        #expect(model.cursorShown)
        #expect(model.handle(.e, typing: false))
        #expect(await eventually { spy.count("archive") == 1 })
    }

    @Test func anEditedReplyIsKept() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, Friday works."
        model.open(maren)
        #expect(model.toast?.text == "Reply kept. Press R to go back to it.")
        model.open(nadia)
        model.startDraft()
        #expect(model.draft.text == "Hi Nadia, Friday works.")
        model.closePane()
        model.startDraft()
        #expect(model.draft.text == "Hi Nadia, Friday works.", "closing the pane keeps it too")
        model.draft.text = ""
        model.closePane()
        model.startDraft()
        #expect(model.draft.text.isEmpty, "a reply cleared by hand stays cleared")
        #expect(spy.count("send") == 0)
    }

    @Test func commandBarListsEmailsBeforeRefresh() {
        let (model, _) = makeModel()
        model.openCommandBar()
        #expect(model.commandItems.first?.action == .open(nadia), "Command-K then Return opens the top email")
        model.commandQuery = "unread"
        #expect(model.commandItems.first?.action == .filterUnread)
    }

    @Test func commandBarSearchesAndRuns() async {
        let (model, spy) = makeModel()
        model.handle(.commandK, typing: false)
        #expect(model.commandOpen)
        model.commandQuery = "signage"
        // What was typed can always be searched for in all of Gmail, as the bar's last line.
        #expect(model.commandItems.map(\.id) == ["open-\(maren)", "search-all"])
        model.commandQuery = "kofi"
        #expect(model.commandItems.first?.action == .open("\(SampleMailService.personal.id)/kofi"))
        model.commandQuery = "december posts"
        #expect(model.commandItems.first?.action == .open(nadia), "matches the subject too")
        await model.runSelectedCommand()
        #expect(!model.commandOpen)
        #expect(model.screen == .email(nadia))
        model.openCommandBar()
        #expect(model.commandItems.prefix(4).map(\.label) == ["Add task from this email", "Draft reply", "Archive", "Back to inbox"])
        model.commandQuery = "draft"
        await model.runSelectedCommand()
        #expect(model.pane == .draft)
        #expect(spy.count("draft") == 0, "opening the pane writes nothing")
        model.handle(.commandK, typing: true)
        #expect(model.commandOpen)
        model.handle(.escape, typing: true)
        #expect(!model.commandOpen)
        #expect(model.pane == .draft, "Esc closes the bar first")
    }

    @Test func signedOutInboxStillWorks() async {
        let (model, spy) = makeModel(scenario: .signedOut)
        #expect(model.status.first?.action == .copy("claude auth login"))
        let marek = "\(SampleMailService.personal.id)/marek"
        #expect(model.groups.unread.map(\.id) == [marek])
        model.open(marek)
        await model.startTask(edit: true)
        #expect(model.taskForm?.title == "playtest saturday?", "with no brief the subject stands in")
        #expect(model.taskForm?.deadline == nil)
        model.closePane()
        model.startDraft()
        model.draft.text = "Hi Marek, yes."
        await model.sendReply()
        #expect(spy.count("send") == 1)
    }
}

@MainActor
@Suite struct SafetyRules {
    /// Every intent except Send and Mark done, many times over, plus snapshots arriving: nothing sends and nothing completes.
    @Test func nothingElseSendsOrCompletes() async {
        let (model, spy) = makeModel()
        model.start()
        for key in [nadia, maren, jonah] {
            model.open(key)
            await model.startTask(edit: true)
            await model.addTask()
            model.startDraft()
            await model.pickDirection("Yes, Friday works")
            model.draft.line = "say yes"
            await model.writeFromLine()
            model.closePane()
            model.notYet()
            await model.markTaskDone()
            model.openInWeb()
            await model.refresh()
            for key in [AppModel.Key.up, .down, .j, .k, .t, .r, .e, .returnKey, .escape, .commandK, .commandK, .commandR] {
                model.handle(key, typing: false)
            }
            model.closePane()
            model.back()
            sync(model, spy)
        }
        // Writing a new email, having it written, closing and reopening it: none of that sends.
        model.startCompose()
        _ = await eventually(.milliseconds(100)) { !model.compose.accountID.isEmpty }
        model.compose.to = "maren@fernhillearlylearning.example"
        model.compose.subject = "Install date"
        model.compose.line = "ask which day the signage goes up"
        await model.compose.write()
        model.compose.close()
        model.startCompose()
        for key in [AppModel.Key.j, .k, .e, .r, .t, .returnKey, .escape] { model.handle(key, typing: false) }
        model.openCommandBar()
        for item in model.commandItems where item.action != .archive {
            await model.run(item)
        }
        _ = await eventually(.milliseconds(300)) { false }
        #expect(spy.count("sendNew") == 0)
        #expect(spy.count("send") == 0)
        #expect(spy.count("completeTask") == 0)
        model.stop()
    }

    @Test func onlyComposeSendCanSendANewEmail() throws {
        let source = try String(contentsOf: appSource("Compose.swift"), encoding: .utf8)
        #expect(source.components(separatedBy: "service.sendNew(").count - 1 == 1)
        let send = try #require(source.range(of: "func send() async"))
        let call = try #require(source.range(of: "service.sendNew("))
        #expect(call.lowerBound > send.lowerBound)
        // A scheduled send is the one other place: ScheduledSendTests checks it is reached only through `deliverScheduled`.
        for file in try appSources() where !["Compose.swift", "SampleMailService.swift", "AppEnvironment.swift", "AppModel+Scheduled.swift"].contains(file.lastPathComponent) {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("sendNew("), "\(file.lastPathComponent)")
        }
    }

    @Test func onlyTwoPlacesCallSendOrComplete() throws {
        let source = try String(contentsOf: appSource("AppModel.swift"), encoding: .utf8)
        #expect(source.components(separatedBy: "service.send(").count - 1 == 1)
        #expect(source.components(separatedBy: "service.completeTask(").count - 1 == 1)
        let send = try #require(source.range(of: "func sendReply()"))
        let complete = try #require(source.range(of: "func markTaskDone()"))
        let sendCall = try #require(source.range(of: "service.send("))
        let completeCall = try #require(source.range(of: "service.completeTask("))
        #expect(sendCall.lowerBound > send.lowerBound && sendCall.lowerBound < (source.range(of: "// MARK: Done prompt")?.lowerBound ?? source.endIndex))
        #expect(completeCall.lowerBound > complete.lowerBound && completeCall.lowerBound < (source.range(of: "func notYet()")?.lowerBound ?? source.endIndex))
        // No other file in the app reaches the service's send or complete.
        for file in try appSources() where file.lastPathComponent != "AppModel.swift" && file.lastPathComponent != "SampleMailService.swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains(".send(OutgoingReply"), "\(file.lastPathComponent)")
            #expect(!text.contains("service.completeTask("), "\(file.lastPathComponent)")
        }
    }

    @Test func viewsDrawOnlyFromTheTheme() throws {
        let banned = try NSRegularExpression(pattern: #"(\(|\s|,)\.(secondary|tertiary|quaternary)\b|accentColor|Color\.primary|Color\.secondary"#)
        for file in try appSources() {
            let text = try String(contentsOf: file, encoding: .utf8)
            let matches = banned.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
            #expect(matches == 0, "\(file.lastPathComponent) uses a system colour")
        }
    }
}

private func appSource(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/WoozyMail/\(name)")
}

private func appSources() throws -> [URL] {
    let folder = appSource("").resolvingSymlinksInPath()
    return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
}

@MainActor
@Test func senderRuleMovesMailBetweenTheFoldAndTheMainList() async throws {
    let service = SampleMailService(now: Date(timeIntervalSince1970: 1_795_000_000), draftDelay: .zero)
    var snapshot = InboxSnapshot()
    for await next in service.snapshots() { snapshot = next; break }
    let bulk = try #require(snapshot.rows.first { $0.thread.isBulk })
    let address = try #require(bulk.ruleAddress)
    await service.setSenderRule(.show, for: address)
    for await next in service.snapshots() { snapshot = next; break }
    let shown = try #require(snapshot.rows.first { $0.id == bulk.id })
    #expect(!shown.thread.isBulk)
    #expect(shown.senderRule == .show)
    await service.setSenderRule(nil, for: address)
    for await next in service.snapshots() { snapshot = next; break }
    #expect(snapshot.rows.first { $0.id == bulk.id }?.thread.isBulk == true)
    #expect(snapshot.rows.first { $0.id == bulk.id }?.senderRule == nil)
}

