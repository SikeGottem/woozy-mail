// Tests Send later with fakes only: the times offered, scheduling a reply and a new email, the Scheduled list, Edit, Cancel with Undo, sending each due one exactly once across relaunches, a failure that waits for Try again, waiting while offline or before the first sync, and replies keeping their thread and files.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

/// The model's clock, moved by hand.
private final class FakeClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let words = "Hi Nadia,\n\nFriday works. I'll send all four drafts through by end of day.\n\nCheers,\nAlex C"

/// A private folder standing in for WOOZY_MAIL_HOME.
private func tempHome() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-scheduled-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A model on the sample mail, its sends counted, with scheduled emails kept in `home`. `synced` lets due ones go.
@MainActor
private func make(home: URL?, clock: FakeClock, sample: SampleMailService? = nil, synced: Bool = true) -> (AppModel, SpyService, SampleMailService) {
    let sample = sample ?? SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, calendar: CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { clock.now }),
                         clock: { clock.now })
    model.openURL = { _ in }
    model.autoDraft = false
    model.sendHold = .zero
    model.useScheduledStore(home.map { ScheduledStore.inFolder($0) })
    if synced { model.scheduled.launchedAt = min(model.scheduled.launchedAt, snapshotNow) }
    model.apply(sample.current)
    return (model, spy, sample)
}

/// A file on disk to attach.
private func makeFile(_ name: String, in folder: URL) -> URL {
    let url = folder.appendingPathComponent(name)
    FileManager.default.createFile(atPath: url.path, contents: Data("proof".utf8))
    return url
}

/// Writes a reply on Nadia's email and schedules it for tomorrow morning.
@MainActor
@discardableResult
private func scheduleReply(_ model: AppModel, files: [URL] = []) async -> ScheduledEmail? {
    model.open(nadia)
    model.startDraft()
    model.draft.text = words
    if !files.isEmpty { model.addReplyFiles(files) }
    model.openSendLater(.reply(nadia))
    guard let first = model.sendLaterOptions.first else { return nil }
    await model.sendLater(at: first.date)
    return model.scheduledReply(nadia)
}

@MainActor
@Suite struct SendLaterTimesTests {
    @Test func theMenuOffersTomorrowMorningTomorrowAfternoonAndMonday() {
        let options = SendLaterTimes.options(now: snapshotNow, morning: 8)
        let calendar = LocalTime.calendar
        #expect(options.map(\.label) == ["Tomorrow morning", "Tomorrow afternoon", "Monday morning"])
        #expect(options.allSatisfy { $0.date > snapshotNow })
        #expect(calendar.component(.hour, from: options[0].date) == 8)
        #expect(Words.dayOffset(options[0].date, from: snapshotNow) == 1)
        #expect(calendar.component(.hour, from: options[1].date) == 13)
        #expect(Words.dayOffset(options[1].date, from: snapshotNow) == 1)
        #expect(calendar.component(.weekday, from: options[2].date) == 2, "Monday")
        #expect(calendar.component(.hour, from: options[2].date) == 8)
    }

    @Test func tomorrowMorningFollowsSettingsHour() {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        model.preferences.snoozeMorningHour = 7
        #expect(LocalTime.calendar.component(.hour, from: model.sendLaterOptions[0].date) == 7)
    }

    @Test func onSundayMondayIsTomorrowAndIsOfferedOnce() {
        let sunday = LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 15))!
        let options = SendLaterTimes.options(now: sunday, morning: 8)
        #expect(options.map(\.label) == ["Tomorrow morning", "Tomorrow afternoon"])
    }

    @Test func beforeFiveTomorrowIsStillToday() {
        let early = LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 2))!
        let options = SendLaterTimes.options(now: early, morning: 8)
        #expect(options.first?.label == "This morning")
        #expect(Words.dayOffset(options[0].date, from: early) == 0)
    }

    @Test func eachOfferSaysTheExactTime() {
        let options = SendLaterTimes.options(now: snapshotNow, morning: 8)
        #expect(SendLaterTimes.exact(options[0].date, now: snapshotNow) == "Fri 27 Nov, 8 am")
    }
}

@MainActor
@Suite struct ScheduleTests {
    @Test func aReplyIsKeptToGoLaterAndNothingIsSent() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let (model, spy, _) = make(home: home, clock: clock)
        let item = try #require(await scheduleReply(model))
        #expect(spy.count("send") == 0, "scheduling sends nothing")
        #expect(model.pane == .none, "the pane closes as after Send")
        #expect(!model.hasKeptDraft(nadia), "the words are not also kept as a draft")
        #expect(item.threadKey == nadia)
        #expect(item.body == words)
        #expect(item.state == .waiting)
        #expect(model.toasts.last?.text.hasPrefix("Sends tomorrow 8 am to") == true)
        // On disk, private.
        let saved = ScheduledStore.inFolder(home).load()
        #expect(saved.map(\.id) == [item.id])
        let permissions = try FileManager.default.attributesOfItem(atPath: ScheduledStore.inFolder(home).url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }

    @Test func aTimeThatHasPassedIsRefused() async {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        model.open(nadia)
        model.startDraft()
        model.draft.text = words
        model.openSendLater(.reply(nadia))
        #expect(await model.sendLater(at: snapshotNow.addingTimeInterval(-60)) == false)
        #expect(model.scheduled.problem == .past)
        #expect(model.scheduled.items.isEmpty)
    }

    @Test func aFileMentionedAndNotAttachedIsAskedAboutFirst() async {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia,\n\nThe drafts are attached.\n\nCheers,\nAlex C"
        model.openSendLater(.reply(nadia))
        let date = model.sendLaterOptions[0].date
        #expect(await model.sendLater(at: date) == false)
        #expect(model.scheduled.problem == .mentionsFile(date))
        #expect(await model.sendLater(at: date, anyway: true))
        #expect(model.scheduledReply(nadia) != nil)
    }

    @Test func aNewEmailIsKeptWithItsPeopleAndTheComposePaneEmpties() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let (model, spy, _) = make(home: home, clock: clock)
        model.startCompose()
        model.compose.accountID = SampleMailService.freelance.id
        model.compose.to = "sam@example.com, lee@example.org"
        model.compose.cc = "kim@example.com"
        model.compose.bcc = "me@example.net"
        model.compose.subject = "Workshop"
        model.compose.body = "Hi Sam,\n\nSee you Monday.\n\nCheers,\nAlex C"
        model.openSendLater(.compose)
        #expect(await model.sendLater(at: model.sendLaterOptions[2].date))
        #expect(spy.count("sendNew") == 0)
        #expect(model.compose.isEmpty && !model.compose.isOpen)
        let item = try #require(model.scheduled.items.first)
        #expect(item.to == ["sam@example.com", "lee@example.org"] && item.cc == ["kim@example.com"] && item.bcc == ["me@example.net"])
        #expect(item.name == "sam@example.com and 1 more")
        #expect(!item.isReply)
    }

    @Test func aNewEmailThatCantGoIsNotScheduled() async {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        model.startCompose()
        model.compose.subject = "No one yet"
        model.openSendLater(.compose)
        #expect(await model.sendLater(at: model.sendLaterOptions[0].date) == false)
        #expect(model.compose.error == "Add who it is going to.")
        #expect(model.scheduled.items.isEmpty)
    }

    @Test func commandShiftReturnOpensTheMenuAndReturnPicks() async {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        model.open(nadia)
        model.startDraft()
        model.draft.text = words
        #expect(model.handle(.commandShiftReturn, typing: true))
        #expect(model.scheduled.menu == .reply(nadia))
        #expect(model.handle(.down, typing: true))
        #expect(model.scheduled.selection == 1)
        #expect(model.handle(.returnKey, typing: true))
        for _ in 0..<100 where model.scheduledReply(nadia) == nil { try? await Task.sleep(for: .milliseconds(5)) }
        let item = model.scheduledReply(nadia)
        #expect(item.map { LocalTime.calendar.component(.hour, from: $0.sendAt) } == 13, "the second line, tomorrow afternoon")
        #expect(model.scheduled.menu == nil)
    }

    @Test func commandShiftReturnDoesNothingOnAReplySendCouldNotSend() {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        model.open(nadia)
        model.startDraft()
        model.draft.text = ""
        #expect(!model.handle(.commandShiftReturn, typing: true))
        #expect(model.scheduled.menu == nil)
    }

    @Test func escClosesTheMenuAndLeavesTheReplyOpen() {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        model.open(nadia)
        model.startDraft()
        model.draft.text = words
        model.openSendLater(.reply(nadia))
        #expect(model.handle(.escape, typing: true))
        #expect(model.scheduled.menu == nil)
        #expect(model.pane == .draft)
    }
}

@MainActor
@Suite struct ScheduledListTests {
    @Test func theListShowsEverythingSoonestFirstAndSearchNarrowsIt() async {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        await scheduleReply(model)
        model.startCompose()
        model.compose.accountID = SampleMailService.freelance.id
        model.compose.to = "sam@example.com"
        model.compose.subject = "Workshop"
        model.compose.body = "Hi Sam,\n\nSee you.\n\nCheers,\nAlex C"
        model.openSendLater(.compose)
        await model.sendLater(at: model.sendLaterOptions[2].date)
        model.compose.close()
        model.filter = .scheduled
        #expect(model.scheduledShown.map(\.subject) == ["December posts", "Workshop"])
        #expect(model.groups.navigable(bulkOpen: true).isEmpty, "scheduled emails are not inbox rows")
        #expect(model.paneSubline == "2 emails waiting to go.")
        model.listQuery = "workshop"
        #expect(model.scheduledShown.map(\.subject) == ["Workshop"])
        #expect(AppModel.ListFilter.more.contains(.scheduled))
    }

    @Test func aThreadWithAReplyScheduledSaysSo() async {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        let item = await scheduleReply(model)
        #expect(item.map { SendLaterTimes.replySends($0.sendAt, now: model.now) } == "Reply sends tomorrow 8 am")
    }
}

@MainActor
@Suite struct EditAndCancelTests {
    @Test func editPutsItBackInTheReplyUnscheduled() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let (model, spy, _) = make(home: home, clock: clock)
        let file = makeFile("proof.pdf", in: home)
        let item = try #require(await scheduleReply(model, files: [file]))
        model.editScheduled(item.id)
        #expect(model.scheduled.items.isEmpty)
        #expect(ScheduledStore.inFolder(home).load().isEmpty)
        #expect(model.openKey == nadia && model.pane == .draft)
        #expect(model.draft.text == words)
        #expect(model.draft.files.map(\.name) == ["proof.pdf"])
        #expect(spy.count("send") == 0)
    }

    @Test func cancelKeepsTheWordsAsADraftAndUndoSchedulesItAgain() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let (model, spy, _) = make(home: home, clock: clock)
        let item = try #require(await scheduleReply(model))
        model.cancelScheduled(item.id)
        #expect(model.scheduled.items.isEmpty)
        #expect(model.keptDraftText(nadia) == words, "the text is kept as a draft")
        #expect(model.toasts.last?.text == "Not scheduled. Kept as a draft")
        #expect(model.toasts.last?.action == Verb.undo)
        model.runToastAction()
        #expect(model.scheduled.items.map(\.id) == [item.id])
        #expect(model.scheduledReply(nadia)?.sendAt == item.sendAt)
        #expect(!model.hasKeptDraft(nadia), "the draft it left goes with Undo")
        #expect(ScheduledStore.inFolder(home).load().map(\.id) == [item.id])
        #expect(spy.count("send") == 0)
    }

    @Test func cancellingANewEmailPutsItBackInCompose() async throws {
        let clock = FakeClock(snapshotNow)
        let (model, _, _) = make(home: nil, clock: clock)
        model.startCompose()
        model.compose.accountID = SampleMailService.freelance.id
        model.compose.to = "sam@example.com"
        model.compose.subject = "Workshop"
        model.compose.body = "Hi Sam,\n\nSee you.\n\nCheers,\nAlex C"
        model.openSendLater(.compose)
        await model.sendLater(at: model.sendLaterOptions[0].date)
        let item = try #require(model.scheduled.items.first)
        model.cancelScheduled(item.id)
        #expect(model.compose.subject == "Workshop" && model.compose.to == "sam@example.com")
        model.runToastAction()
        #expect(model.compose.isEmpty)
        #expect(model.scheduled.items.count == 1)
    }
}

@MainActor
@Suite struct ScheduledSendingTests {
    @Test func dueSendsExactlyOnceAcrossRelaunches() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let (first, firstSpy, _) = make(home: home, clock: clock, sample: sample)
        let item = try #require(await scheduleReply(first))
        // Not due yet: a check sends nothing.
        await first.checkScheduled()
        #expect(firstSpy.count("send") == 0)

        // The app is closed past the time, then opens again.
        clock.now = item.sendAt.addingTimeInterval(3600)
        // The inbox as this launch's first sync has it: that sync lets it go, by itself.
        let later = SampleMailService(now: clock.now, draftDelay: .zero)
        let (second, secondSpy, _) = make(home: home, clock: clock, sample: later, synced: false)
        for _ in 0..<400 where !second.scheduled.items.isEmpty || second.scheduled.checking { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(second.scheduled.synced)
        await second.checkScheduled()
        #expect(secondSpy.count("send") == 1)
        #expect(second.scheduled.items.isEmpty)
        #expect(ScheduledStore.inFolder(home).load().isEmpty)
        #expect(second.toasts.contains { $0.text == "Sent 1 scheduled email that was due while Woozy Mail was closed" && $0.action == nil })
        #expect(later.sentReplies.map(\.body) == [words])

        let (third, thirdSpy, _) = make(home: home, clock: clock, sample: later)
        await third.checkScheduled()
        #expect(thirdSpy.count("send") == 0, "never twice")
        #expect(later.sentReplies.count == 1)
    }

    @Test func oneLeftSendingWhenTheAppStoppedIsNeverSentAgainByItself() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let (first, _, _) = make(home: home, clock: clock)
        let item = try #require(await scheduleReply(first))
        var left = item
        left.state = .sending
        #expect(ScheduledStore.inFolder(home).save([left]))
        clock.now = item.sendAt.addingTimeInterval(60)
        let (second, spy, _) = make(home: home, clock: clock)
        await second.checkScheduled()
        #expect(spy.count("send") == 0)
        let back = try #require(second.scheduled.item(item.id))
        #expect(back.state == .failed && back.maySent)
        #expect(back.reason?.hasPrefix(AppModel.maySentWords) == true)
        // Only his click sends it again.
        await second.sendScheduledNow(item.id)
        #expect(spy.count("send") == 1)
        #expect(second.scheduled.items.isEmpty)
    }

    @Test func aFailureStaysInScheduledWithItsReasonAndIsNotRetriedByItself() async throws {
        let clock = FakeClock(snapshotNow)
        let (model, spy, sample) = make(home: tempHome(), clock: clock)
        let item = try #require(await scheduleReply(model))
        sample.sendFailure = "Gmail said the account needs signing in again."
        clock.now = item.sendAt.addingTimeInterval(1)
        await model.checkScheduled()
        let failed = try #require(model.scheduled.item(item.id))
        #expect(failed.state == .failed)
        #expect(failed.reason == "Not sent: Gmail said the account needs signing in again.")
        #expect(model.toasts.last?.action == "Show")
        clock.now = clock.now.addingTimeInterval(30)
        await model.checkScheduled()
        await model.checkScheduled()
        #expect(spy.count("send") == 1, "no loop: it waits for Try again")
        sample.sendFailure = nil
        await model.sendScheduledNow(item.id)
        #expect(spy.count("send") == 2)
        #expect(model.scheduled.items.isEmpty)
        #expect(model.toasts.last?.text.hasPrefix("Sent to") == true)
    }

    @Test func offlineItWaitsAndGoesOnceBack() async throws {
        let clock = FakeClock(snapshotNow)
        let (model, spy, _) = make(home: tempHome(), clock: clock)
        let item = try #require(await scheduleReply(model))
        clock.now = item.sendAt.addingTimeInterval(1)
        model.isOffline = true
        await model.checkScheduled()
        #expect(spy.count("send") == 0)
        #expect(model.scheduled.item(item.id)?.state == .waiting)
        #expect(model.scheduled.item(item.id).flatMap(model.scheduledWaiting) == "Waits until you're back online", "it says why it hasn't gone")
        model.isOffline = false
        await model.checkScheduled()
        #expect(spy.count("send") == 1)
        #expect(model.toasts.last?.text.hasPrefix("Sent to") == true)
        #expect(model.toasts.last?.action == nil, "nothing to undo: it has gone")
    }

    @Test func nothingGoesBeforeTheFirstSyncOfTheLaunch() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let (first, _, sample) = make(home: home, clock: clock)
        let item = try #require(await scheduleReply(first))
        clock.now = item.sendAt.addingTimeInterval(3600)
        // The cached inbox, last synced before this launch.
        let (second, spy, _) = make(home: home, clock: clock, sample: sample, synced: false)
        await second.checkScheduled()
        #expect(!second.scheduled.synced)
        #expect(spy.count("send") == 0)
        #expect(second.scheduled.item(item.id).flatMap(second.scheduledWaiting) == "Waits for mail to check in")
    }

    @Test func anAccountThatNeverSyncsHoldsNothingBackPastThreeMinutes() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let (first, _, sample) = make(home: home, clock: clock)
        let item = try #require(await scheduleReply(first))
        clock.now = item.sendAt.addingTimeInterval(3600)
        // The cached inbox, last synced before this launch.
        let (second, spy, _) = make(home: home, clock: clock, sample: sample, synced: false)
        second.releaseScheduledIfSyncIsLate()
        #expect(!second.scheduled.synced, "not yet: the launch is new")
        clock.now = clock.now.addingTimeInterval(181)
        second.releaseScheduledIfSyncIsLate()
        #expect(second.scheduled.synced)
        await second.checkScheduled()
        #expect(spy.count("send") == 1)
    }

    @Test func aReplyKeepsItsThreadWhoItGoesToAndTheMessageItAnswers() async throws {
        let clock = FakeClock(snapshotNow)
        let (model, _, sample) = make(home: tempHome(), clock: clock)
        model.open(nadia)
        model.startDraft()
        model.draft.replyAll = false
        let answering = model.draft.answering
        model.draft.text = words
        model.openSendLater(.reply(nadia))
        await model.sendLater(at: model.sendLaterOptions[0].date)
        clock.now = clock.now.addingTimeInterval(86_400)
        await model.checkScheduled()
        let sent = try #require(sample.sentReplies.last)
        #expect(sent.threadKey == nadia)
        #expect(sent.replyAll == false)
        #expect(sent.answering == answering && answering != nil)
        #expect(sent.body == words)
    }

    @Test func someoneWritingBeforeItGoesHoldsItBackForEdit() async throws {
        let clock = FakeClock(snapshotNow)
        let (model, spy, sample) = make(home: tempHome(), clock: clock)
        let item = try #require(await scheduleReply(model))
        sample.receive(on: nadia, body: "Actually, could I get them by Wednesday?")
        model.apply(sample.current)
        clock.now = item.sendAt.addingTimeInterval(1)
        await model.checkScheduled()
        let held = try #require(model.scheduled.item(item.id))
        #expect(held.state == .failed && held.newer)
        await model.sendScheduledNow(item.id)
        #expect(spy.count("send") == 1, "Try again is not offered: it is edited first")
    }

    @Test func filesAreCopiedAndGoEvenIfTheOriginalIsGone() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let (model, _, sample) = make(home: home, clock: clock)
        let original = makeFile("proof.pdf", in: tempHome())
        let item = try #require(await scheduleReply(model, files: [original]))
        let copy = try #require(item.fileURLs.first)
        #expect(copy.path.hasPrefix(ScheduledStore.inFolder(home).filesFolder.path))
        try FileManager.default.removeItem(at: original)
        clock.now = item.sendAt.addingTimeInterval(1)
        await model.checkScheduled()
        let sent = try #require(sample.sentReplies.last)
        #expect(sent.attachments == [copy])
        #expect(!FileManager.default.fileExists(atPath: copy.path), "the app's own copy goes once it has gone")
    }

    @Test func aNewEmailGoesWithEverythingItWasScheduledWith() async throws {
        let home = tempHome()
        let clock = FakeClock(snapshotNow)
        let (model, spy, sample) = make(home: home, clock: clock)
        model.startCompose()
        model.compose.accountID = SampleMailService.freelance.id
        model.compose.to = "sam@example.com"
        model.compose.bcc = "me@example.net"
        model.compose.subject = "Workshop"
        model.compose.body = "Hi Sam,\n\nSee you.\n\nCheers,\nAlex C"
        model.compose.addFiles([makeFile("plan.pdf", in: tempHome())])
        model.openSendLater(.compose)
        await model.sendLater(at: model.sendLaterOptions[0].date)
        clock.now = clock.now.addingTimeInterval(2 * 86_400)
        await model.checkScheduled()
        #expect(spy.count("sendNew") == 1)
        let sent = try #require(sample.sentNew.last)
        #expect(sent.to == ["sam@example.com"] && sent.bcc == ["me@example.net"] && sent.subject == "Workshop")
        #expect(sent.attachments.map(\.lastPathComponent) == ["plan.pdf"])
        #expect(model.toasts.last?.text == "Sent to sam@example.com")
    }

    /// The provider is reached from one function only, and that function is called only by the due check and his own click.
    @Test func aScheduledSendReachesTheProviderFromOnePlace() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/WoozyMail/AppModel+Scheduled.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        #expect(source.components(separatedBy: "service.send(").count - 1 == 1)
        #expect(source.components(separatedBy: "service.sendNew(").count - 1 == 1)
        let deliver = try #require(source.range(of: "func deliverScheduled("))
        let end = try #require(source.range(of: "private func sayWhatWent("))
        for call in ["service.send(", "service.sendNew("] {
            let found = try #require(source.range(of: call))
            #expect(found.lowerBound > deliver.lowerBound && found.lowerBound < end.lowerBound, "\(call) is inside deliverScheduled")
        }
        // Called from the due check and from Try again, nowhere else.
        #expect(source.components(separatedBy: "await deliverScheduled(").count - 1 == 2)
    }

    @Test func anUnreadableFileIsPutAsideNotWrittenOver() throws {
        let home = tempHome()
        let store = ScheduledStore.inFolder(home)
        try Data("not json".utf8).write(to: store.url)
        #expect(store.load().isEmpty)
        let aside = try FileManager.default.contentsOfDirectory(atPath: home.path).filter { $0.hasPrefix("scheduled.unreadable-") }
        #expect(aside.count == 1)
    }
}
