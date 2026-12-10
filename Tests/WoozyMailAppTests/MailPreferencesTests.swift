// Tests Settings' Mail and Writing choices as the app acts on them: Undo send and Undo times, where an archive lands, marking read on open, whom a reply goes to, pictures from the web, plain text first, the poll interval and draft writer handed to the service, the list's opening filter and fold, and the snooze hours, each at its default (what the app did before) and at every other choice.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore
import WoozyMailLocal
import WoozyMailService

@MainActor
private func makeModel(graceZero: Bool = true, defaults: UserDefaults? = nil,
                       html: [(key: String, id: String, html: String)] = []) -> (AppModel, SpyService, SampleMailService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    // Before the first snapshot, which starts preparing pages ahead.
    for page in html { sample.setBodyHTML(page.html, threadKey: page.key, messageID: page.id) }
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow }, defaults: defaults)
    model.openURL = { _ in }
    if graceZero { model.archiveGrace = .zero }
    model.autoDraft = false
    model.apply(sample.current)
    return (model, spy, sample)
}

@MainActor
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

/// Long enough for a task started now to have run, to check that something did not happen.
private func settle() async { try? await Task.sleep(for: .milliseconds(60)) }

/// An engine and task bridge that do nothing, for building a live service that reads no mail.
private struct QuietEngine: BriefEngine {
    func status() async -> EngineStatus { .missing }
    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief { throw MailError("no") }
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String { "" }
    func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String { draft }
}

private struct QuietTodo: TodoBridge {
    func isAvailable() async -> Bool { false }
    func addTask(_ task: NewTask) async throws -> CreatedTask { throw MailError("no") }
    func completeTask(id: Int) async throws {}
    func projects() async -> [String] { [] }
    func undoChange(id: String) async throws {}
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let maren = "\(SampleMailService.freelance.id)/fernhill"
private let newsletter = "\(SampleMailService.freelance.id)/bulk-1"

@MainActor
@Suite struct MailChoicesAreWired {
    @Test func everyMailAndWritingChoiceIsWired() {
        for key in Preferences.Key.allCases where key.page == .mail || key == .draftWriter {
            #expect(Preferences.isWired(key), "\(key.rawValue)")
        }
    }
}

// MARK: - Undo send

@MainActor
@Suite struct UndoSendChoice {
    @Test func testsAndPicturesKeepTheirOwnHoldUntilTheAppFollowsSettings() {
        let (model, _, _) = makeModel()
        #expect(model.sendHold == .zero, "a bare model sends at once, as tests have it")
        model.preferences.undoSendSeconds = 30
        #expect(model.sendHold == .zero, "nothing follows Settings until the app says so")
        model.sendHold = .milliseconds(150)
        #expect(model.compose.sendHold == .milliseconds(150))
    }

    @Test func theAppHoldsForEightSecondsUnlessChanged() {
        let (model, _, _) = makeModel()
        model.followUndoSend()
        #expect(model.sendHold == .seconds(8) && model.compose.sendHold == .seconds(8), "the app's hold before Settings")
        for seconds in [0, 5, 15, 30] {
            model.preferences.undoSendSeconds = seconds
            #expect(model.sendHold == .seconds(seconds) && model.compose.sendHold == .seconds(seconds))
        }
        model.preferences.reset(.mail)
        #expect(model.sendHold == .seconds(8))
    }

    @Test func offSendsAtOnce() async {
        let (model, spy, _) = makeModel()
        model.followUndoSend()
        model.preferences.undoSendSeconds = 0
        model.open(maren)
        model.startDraft()
        model.draft.text = "Hi Maren, approved."
        await model.sendReply()
        #expect(model.heldSends.isEmpty)
        #expect(await waitFor { spy.count("send") == 1 })
    }

    @Test func aSendAlreadyHeldKeepsItsTime() async {
        let (model, spy, _) = makeModel()
        model.followUndoSend()
        model.preferences.undoSendSeconds = 30
        model.open(maren)
        model.startDraft()
        model.draft.text = "Hi Maren, approved."
        await model.sendReply()
        #expect(model.heldSends.count == 1)
        #expect(model.toasts.last { $0.countdown }?.duration == .seconds(30))
        model.preferences.undoSendSeconds = 0
        await settle()
        #expect(model.heldSends.count == 1 && spy.count("send") == 0, "the change applies to the next send")
        #expect(model.toasts.last { $0.countdown }?.duration == .seconds(30))
        model.undoSend(model.heldSends[0].id)
    }
}

// MARK: - Undo stays for

@MainActor
@Suite struct UndoTimeChoice {
    @Test func sevenSecondsUnlessChanged() async {
        let (model, _, _) = makeModel(graceZero: false)
        #expect(model.undoTime == AppModel.undoGrace && model.archiveGrace == .seconds(7))
        await model.toggleStar(nadia)
        #expect(model.toasts.last { $0.text == "Starred" }?.duration == .seconds(7))
    }

    @Test func undoToastsAndTheArchiveWaitFollowTheChoice() async {
        for seconds in [5, 10, 15] {
            let (model, spy, _) = makeModel(graceZero: false)
            model.preferences.undoSeconds = seconds
            #expect(model.archiveGrace == .seconds(seconds))
            await model.toggleStar(nadia)
            #expect(model.toasts.last { $0.text == "Starred" }?.duration == .seconds(seconds))
            await model.archive(maren)
            #expect(model.toasts.last { $0.text.hasPrefix("Archived") }?.duration == .seconds(seconds) + .milliseconds(400))
            #expect(spy.count("archive") == 0, "still waiting out the Undo time")
            model.undoArchive()
        }
    }

    @Test func aBatchFollowsItToo() async {
        let (model, spy, _) = makeModel(graceZero: false)
        model.preferences.undoSeconds = 15
        await model.archiveAllBulk()
        #expect(model.toasts.last { $0.text.hasPrefix("Archived") }?.duration == .seconds(15) + .milliseconds(400))
        #expect(spy.count("archive") == 0)
        model.undoBatch()
    }

    @Test func aGraceSetByATestWins() async {
        let (model, spy, _) = makeModel()
        model.preferences.undoSeconds = 15
        #expect(model.archiveGrace == .zero)
        await model.archive(maren)
        #expect(spy.count("archive") == 1, "archived at once")
    }
}

// MARK: - After archiving

@MainActor
@Suite struct AfterArchiveChoice {
    /// Archives the open email (Nadia's) and says what is on show after it.
    private func archiveOpen(_ choice: AfterArchive, wide: Bool) async -> AppModel.Screen {
        let (model, _, _) = makeModel()
        model.advanceAfterArchive = wide
        model.preferences.afterArchive = choice
        model.open(nadia)
        await model.archive()
        return model.screen
    }

    private func snoozeOpen(_ choice: AfterArchive, wide: Bool) async -> AppModel.Screen {
        let (model, _, _) = makeModel()
        model.advanceAfterArchive = wide
        model.preferences.afterArchive = choice
        model.open(nadia)
        await model.snooze(until: snapshotNow.addingTimeInterval(86_400))
        return model.screen
    }

    @Test func automaticIsTheNextWhenWideAndTheListWhenNarrow() async {
        if case .email(let key) = await archiveOpen(.automatic, wide: true) { #expect(key != nadia) } else { Issue.record("the next email opens") }
        #expect(await archiveOpen(.automatic, wide: false) == .inbox)
        if case .email(let key) = await snoozeOpen(.automatic, wide: true) { #expect(key != nadia) } else { Issue.record("snooze too") }
        #expect(await snoozeOpen(.automatic, wide: false) == .inbox)
    }

    @Test func theNextEmailEvenWhenNarrow() async {
        if case .email(let key) = await archiveOpen(.nextEmail, wide: false) { #expect(key != nadia) } else { Issue.record("the next email opens") }
        if case .email(let key) = await snoozeOpen(.nextEmail, wide: false) { #expect(key != nadia) } else { Issue.record("snooze too") }
    }

    @Test func backToTheListEvenWhenWide() async {
        #expect(await archiveOpen(.backToList, wide: true) == .inbox)
        #expect(await snoozeOpen(.backToList, wide: true) == .inbox)
        let (model, _, _) = makeModel()
        model.preferences.afterArchive = .backToList
        model.open(nadia)
        let next = model.navigable.map(\.id).drop { $0 != nadia }.dropFirst().first
        await model.archive()
        #expect(model.selectedKey == next, "the next email is selected in the list")
    }
}

// MARK: - Marks read on open

@MainActor
@Suite struct MarkReadChoice {
    @Test func openingMarksReadUnlessChanged() async {
        let (model, spy, _) = makeModel()
        #expect(model.row(nadia)?.thread.isUnread == true)
        model.open(nadia)
        #expect(await waitFor { spy.count("markRead") == 1 })
        #expect(model.row(nadia)?.thread.isUnread == false)
    }

    @Test func offOpeningNeverMarksReadButUStill() async {
        let (model, spy, _) = makeModel()
        model.preferences.marksReadOnOpen = false
        model.open(nadia)
        await settle()
        #expect(spy.count("markRead") == 0)
        #expect(model.row(nadia)?.thread.isUnread == true && model.openRow?.thread.isUnread == true)
        await model.toggleUnread()
        #expect(spy.count("markRead") == 1, "U marks it read")
        #expect(model.row(nadia)?.thread.isUnread == false)
    }

    @Test func offTheEmailBesideTheCalendarStaysUnreadToo() async {
        let (model, spy, _) = makeModel()
        model.preferences.marksReadOnOpen = false
        model.oneScreen = true
        model.show(.calendar)
        model.showEmail(nadia)
        #expect(model.openKey == nadia)
        await settle()
        #expect(spy.count("markRead") == 0)
    }
}

// MARK: - Reply goes to

@MainActor
@Suite struct ReplyChoice {
    @Test func everyoneUnlessChanged() {
        let (model, _, _) = makeModel()
        model.open(maren)
        model.startDraft()
        #expect(model.draft.replyAll)
    }

    @Test func onlyTheSender() async {
        let (model, _, sample) = makeModel()
        model.preferences.replyDefault = .reply
        model.open(maren)
        model.startDraft()
        #expect(!model.draft.replyAll)
        model.draft.text = "Hi Maren, approved."
        await model.sendReply()
        #expect(await waitFor { sample.sentReplies.count == 1 })
        #expect(sample.sentReplies.first?.replyAll == false)
    }

    @Test func aKeptReplyKeepsItsOwn() {
        let (model, _, _) = makeModel()
        model.open(maren)
        model.startDraft()
        model.draft.text = "Hi Maren, one thing."
        #expect(model.draft.replyAll)
        model.closePane()
        model.preferences.replyDefault = .reply
        model.startDraft()
        #expect(model.draft.text == "Hi Maren, one thing." && model.draft.replyAll, "left going to everyone, it still does")
        model.draft.replyAll = false
        model.closePane()
        model.preferences.replyDefault = .replyAll
        model.startDraft()
        #expect(!model.draft.replyAll, "left going to the sender, it still does")
    }
}

// MARK: - Pictures from the web

@MainActor
@Suite struct PicturesChoice {
    private let other = "\(SampleMailService.personal.id)/bulk-2"

    private func openNewsletter(withPicture: Bool = true) async -> (AppModel, SampleMailService) {
        let pictured = SampleMailService.sampleNewsletterWithPicture
        let (model, _, sample) = makeModel(html: withPicture ? [(newsletter, "bulk-1-1", pictured), (other, "bulk-2-1", pictured)] : [])
        model.open(newsletter)
        #expect(await waitFor { model.htmlPages["bulk-1-1"] != nil })
        return (model, sample)
    }

    @Test func thePageRuleAllowsWebPicturesOrNone() {
        let page = BodyHTML.document(for: SampleMailService.sampleNewsletterWithPicture)
        #expect(page.contains("img-src https: data:"))
        let off = BodyHTML.withoutWebPictures(page)
        #expect(off.contains("img-src data:") && !off.contains("img-src https:"))
        #expect(BodyHTML.hasWebPictures(page))
        #expect(!BodyHTML.hasWebPictures(BodyHTML.document(for: SampleMailService.sampleNewsletter)), "a tracking pixel and a data picture are not")
        #expect(BodyHTML.hasWebPictures(#"<td style="background:url('https://x.example/a.png')">"#))
        #expect(BodyHTML.hasWebPictures(#"<td background="https://x.example/a.png">"#))
        #expect(!BodyHTML.hasWebPictures(#"<img src="http://x.example/a.png" width="300">"#), "plain http never loads anyway")
    }

    @Test func picturesLoadUnlessChanged() async {
        let (model, _) = await openNewsletter()
        #expect(model.page(for: "bulk-1-1", in: newsletter)?.contains("img-src https: data:") == true)
        #expect(!model.picturesOff("bulk-1-1", in: newsletter))
    }

    @Test func blockedNothingLoadsUntilShowPicturesForThatEmail() async {
        let (model, _) = await openNewsletter()
        let loaded = model.page(for: "bulk-1-1", in: newsletter)
        model.preferences.remoteImages = .block
        let blocked = model.page(for: "bulk-1-1", in: newsletter)
        #expect(blocked != loaded, "the page with pictures in is never the one shown")
        #expect(blocked?.contains("img-src data:") == true && blocked?.contains("img-src https:") == false)
        #expect(model.picturesOff("bulk-1-1", in: newsletter))

        // Another designed email with a picture from the web stays off when this one is let in.
        model.open(other)
        #expect(await waitFor { model.htmlPages["bulk-2-1"] != nil })
        model.showPictures(newsletter)
        #expect(model.page(for: "bulk-1-1", in: newsletter) == loaded && !model.picturesOff("bulk-1-1", in: newsletter))
        #expect(model.picturesOff("bulk-2-1", in: other), "for that email only")

        // Back to Load: nothing is off; Block again: the one let in stays in for the session.
        model.preferences.remoteImages = .load
        #expect(!model.picturesOff("bulk-2-1", in: other) && model.page(for: "bulk-2-1", in: other)?.contains("img-src https:") == true)
        model.preferences.remoteImages = .block
        #expect(!model.picturesOff("bulk-1-1", in: newsletter) && model.picturesOff("bulk-2-1", in: other))
    }

    @Test func anEmailWithNoWebPicturesSaysNothing() async {
        let (model, _) = await openNewsletter(withPicture: false)
        model.preferences.remoteImages = .block
        #expect(!model.picturesOff("bulk-1-1", in: newsletter))
    }
}

// MARK: - Plain text first

@MainActor
@Suite struct PlainTextChoice {
    @Test func designedUnlessChanged() {
        let (model, _, _) = makeModel()
        #expect(!model.showsPlainText(newsletter))
        model.setPlainText(true, for: newsletter)
        #expect(model.showsPlainText(newsletter))
    }

    @Test func plainFirstAndEachEmailsButtonFlipsIt() {
        let (model, _, _) = makeModel()
        let other = "\(SampleMailService.personal.id)/bulk-2"
        model.preferences.plainTextFirst = true
        #expect(model.showsPlainText(newsletter) && model.showsPlainText(other))
        model.setPlainText(false, for: newsletter)
        #expect(!model.showsPlainText(newsletter), "Show the sender's layout, for that email")
        #expect(model.showsPlainText(other))
        model.preferences.plainTextFirst = false
        #expect(!model.showsPlainText(newsletter) && !model.showsPlainText(other))
    }
}

// MARK: - The poll interval and the draft writer, handed to the service

@MainActor
@Suite struct ServiceChoices {
    @Test func theIntervalAndWriterArePushedAtLaunchAndOnEachChange() {
        let (model, _, _) = makeModel()
        var intervals: [Int] = []
        var writers: [DraftWriter] = []
        model.setsRefreshInterval = { intervals.append($0) }
        model.setsDraftWriter = { writers.append($0) }
        model.pushServicePreferences()
        #expect(intervals == [30] && writers == [.claudeWhenAvailable], "what the service did before")
        for seconds in [60, 300, 900] { model.preferences.refreshSeconds = seconds }
        model.preferences.draftWriter = .onDeviceOnly
        #expect(intervals == [30, 60, 300, 900])
        #expect(writers == [.claudeWhenAvailable, .onDeviceOnly])
    }

    @Test func theLaunchingServicePassesThemOn() async {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-prefs-\(UUID().uuidString).sqlite")
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-prefs-home-\(UUID().uuidString)", isDirectory: true)
        let service = LaunchingMailService(home: home, discover: { _ in [] }, makeProviders: { _ in [] },
                                           build: { LiveMailService(providers: $0, engine: QuietEngine(), todo: QuietTodo(), storePath: store, pollInterval: 30) })
        #expect(await service.pollInterval() == 30)
        service.setPollInterval(seconds: 300)
        var moved = false
        for _ in 0..<400 where !moved {
            moved = await service.pollInterval() == 300
            if !moved { try? await Task.sleep(for: .milliseconds(5)) }
        }
        #expect(moved)
        #expect(!service.writer.onDeviceOnly)
        service.setDraftWriter(DraftWriter.onDeviceOnly)
        #expect(service.writer.onDeviceOnly)
        service.setDraftWriter(DraftWriter.claudeWhenAvailable)
        #expect(!service.writer.onDeviceOnly)
        try? FileManager.default.removeItem(at: store)
    }
}

// MARK: - The list opens on, and receipts

@MainActor
@Suite struct OpeningListChoices {
    private func defaults(saved: AppState?) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "woozy-mail-prefs-\(UUID().uuidString)")!
        saved?.save(to: defaults)
        return defaults
    }

    private func saved(filter: AppModel.ListFilter, bulkOpen: Bool) -> AppState {
        AppState(mode: "mail", filter: filter.rawValue, bulkOpen: bulkOpen, span: "week", periodStart: snapshotNow, savedAt: snapshotNow)
    }

    @Test func whereYouLeftOffUnlessChanged() {
        let (model, _, _) = makeModel(defaults: defaults(saved: saved(filter: .starred, bulkOpen: true)))
        model.restoreState()
        #expect(model.filter == .starred && model.bulkOpen)
        let (fresh, _, _) = makeModel(defaults: defaults(saved: nil))
        fresh.restoreState()
        #expect(fresh.filter == .all && !fresh.bulkOpen, "nothing saved, nothing changes")
    }

    @Test func aFilterNamedWinsOverTheSavedOne() {
        for (choice, filter) in [(OpeningFilter.all, AppModel.ListFilter.all), (.unread, .unread), (.important, .important)] {
            let (model, _, _) = makeModel(defaults: defaults(saved: saved(filter: .starred, bulkOpen: false)))
            model.preferences.openingFilter = choice
            model.restoreState()
            #expect(model.filter == filter)
            let (fresh, _, _) = makeModel(defaults: defaults(saved: nil))
            fresh.preferences.openingFilter = choice
            fresh.restoreState()
            #expect(fresh.filter == filter, "with nothing saved too")
        }
    }

    @Test func receiptsFoldedOrOpenWinOverTheSavedFold() {
        let (folded, _, _) = makeModel(defaults: defaults(saved: saved(filter: .all, bulkOpen: true)))
        folded.preferences.receiptsStartOpen = .folded
        folded.restoreState()
        #expect(!folded.bulkOpen)
        let (open, _, _) = makeModel(defaults: defaults(saved: saved(filter: .all, bulkOpen: false)))
        open.preferences.receiptsStartOpen = .open
        open.restoreState()
        #expect(open.bulkOpen)
        let (fresh, _, _) = makeModel(defaults: defaults(saved: nil))
        fresh.preferences.receiptsStartOpen = .open
        fresh.restoreState()
        #expect(fresh.bulkOpen, "with nothing saved too")
    }
}

// MARK: - Snooze hours

@MainActor
@Suite struct SnoozeHourChoices {
    @Test func theDefaultsAreTheTimesBefore() {
        let (model, _, _) = makeModel()
        let before = SnoozeTimes.options(now: snapshotNow)
        #expect(model.snoozeOptions.map(\.label) == before.map(\.label))
        #expect(model.snoozeOptions.map(\.date) == before.map(\.date))
        #expect(model.snoozeOptions.map { Words.clock($0.date) } == ["5 pm", "8 am", "9 am", "8 am"])
    }

    @Test func eachHourMovesItsTimesEverywhere() async {
        let (model, spy, _) = makeModel()
        model.preferences.snoozeMorningHour = 6
        model.preferences.snoozeWeekendHour = 11
        model.preferences.snoozeLaterHours = 1
        let options = model.snoozeOptions
        // Thursday 2:10 pm: an hour on is 3 pm; Friday morning at 6; Saturday at 11; Monday at 6.
        #expect(options.map(\.label) == ["Later today", "Tomorrow morning", "This weekend", "Next week"])
        #expect(options.map { Words.clock($0.date) } == ["3 pm", "6 am", "11 am", "6 am"])
        #expect(model.snoozePickerStart == options[1].date, "the picker starts at tomorrow morning's hour")

        // The command bar lists the same times in the same words.
        model.open(nadia)
        let bar = model.commandItems.filter { $0.id.hasPrefix("snooze-") }
        #expect(bar.map(\.hint) == options.map { SnoozeTimes.words($0.date, now: snapshotNow) })

        // Picking one from the menu snoozes to that time.
        model.openSnoozeMenu(nadia)
        model.snoozeSelection = 1
        #expect(model.handleSnoozeMenu(.returnKey) == true)
        #expect(await waitFor { spy.count("snooze") == 1 })
        #expect(await waitFor { model.toasts.contains { $0.text == "Snoozed until tomorrow 6 am" } })
    }

    @Test func thisMorningUsesTheMorningHourBeforeFive() {
        let early = LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 4))!
        let options = SnoozeTimes.options(now: early, morning: 7, weekend: 10, laterHours: 2)
        #expect(options.first?.label == "This morning" && Words.clock(options[0].date) == "7 am")
    }
}

@MainActor
@Suite struct SnoozeAndReplyEdges {
    @Test func laterTodayIsNeverTomorrow() {
        let evening = LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 17, minute: 45))!
        #expect(!SnoozeTimes.options(now: evening, laterHours: 6).contains { $0.label == "Later today" }, "23:45 rounds to midnight")
        let later = SnoozeTimes.options(now: evening, laterHours: 4).first { $0.label == "Later today" }
        #expect(later.map { SnoozeTimes.words($0.date, now: evening) } == "10 pm today")
    }

    @Test func theWaitingReplysSendNamesWhomSettingsSays() {
        let (model, _, _) = makeModel()
        model.open(maren)
        guard let row = model.openRow else { Issue.record("no row"); return }
        let everyone = model.replyWords(row).sendTo
        #expect(model.replyWords(row).others && everyone != model.replyWords(row).sender, "Maren's email copies Priya")
        model.preferences.replyDefault = .reply
        #expect(model.replyWords(row).sendTo == model.replyWords(row).sender, "only the sender, before the pane is open")
        model.startDraft()
        model.draft.replyAll = true
        #expect(model.replyWords(row).sendTo == everyone, "the open pane's choice wins")
    }
}
