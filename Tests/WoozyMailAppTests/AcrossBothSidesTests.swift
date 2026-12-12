// Tests what makes mail and calendar one app: the command bar on each side, the key sheet and its table, the menus' flags, the toast stack that keeps every Undo, Undo send and the flush on quit, remembered state and kept drafts, plain status words, and the reading flow.
import AppKit
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let maren = "\(SampleMailService.freelance.id)/fernhill"
private let kofi = "\(SampleMailService.personal.id)/kofi"
private let jonah = "\(SampleMailService.personal.id)/jonah"

/// A model on sample mail and the sample calendar, with archives at once and no automatic drafts, as the other app tests have it.
@MainActor
private func makeModel(defaults: UserDefaults? = nil, drafts: DraftStore? = nil, clock: @escaping () -> Date = { snapshotNow }) async -> (AppModel, SpyService, SampleCalendarSource) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let source = SampleCalendarSource(now: snapshotNow)
    let calendar = CalendarModel(source: source, clock: clock)
    calendar.deleteGrace = .zero
    let model = AppModel(service: spy, calendar: calendar, clock: clock, defaults: defaults, drafts: drafts)
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    await calendar.refresh()
    model.apply(sample.current)
    return (model, spy, source)
}

@MainActor
private func waitFor(_ timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now.advanced(by: timeout)
    while clock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private func day(_ d: Int, _ m: Int, _ y: Int = 2026) -> Date { LocalTime.calendar.date(from: DateComponents(year: y, month: m, day: d))! }

// MARK: - The command bar on both sides

@MainActor
@Suite struct CommandBarOnBothSides {
    @Test func onTheCalendarSideItOffersCalendarThingsOnly() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        model.openCommandBar()
        let labels = model.commandItems.map(\.label)
        #expect(labels.first == "New event")
        #expect(labels.contains("Today") && labels.contains("Next week") && labels.contains("Previous week"))
        #expect(labels.contains("Day") && labels.contains("Week") && labels.contains("Month"))
        #expect(labels.contains("Hide Personal") && labels.contains("Hide Northfield"))
        #expect(labels.contains("Refresh calendar") && labels.contains("Show mail"))
        #expect(!labels.contains("Archive") && !labels.contains("Draft reply") && !labels.contains { $0.contains("receipts") })
        #expect(!model.commandItems.contains { if case .open = $0.action { true } else { false } }, "no emails to open from here")
        #expect(model.commandItems.first { $0.label == "New event" }?.hint == "N")
        model.calendar.setSpan(.month)
        #expect(model.commandItems.contains { $0.label == "Next month" && $0.hint == "J" })
    }

    @Test func aTypedDayIsOfferedAndRunningItShowsThatPeriod() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        model.openCommandBar()
        model.commandQuery = "3 dec"
        let first = model.commandItems.first
        #expect(first?.label == "Go to Thu 3 Dec")
        #expect(first?.action == .goTo(day(3, 12)))
        await model.runSelectedCommand()
        #expect(!model.commandOpen)
        #expect(model.mode == .calendar)
        #expect(model.calendar.contains(day(3, 12)))
        #expect(model.calendar.periodStart == day(30, 11), "the week of Monday 30 November")
    }

    @Test func aTypedTitleFindsTheEventAndOpensIt() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        model.openCommandBar()
        model.commandQuery = "december shoot"
        let item = model.commandItems.first
        #expect(item?.label == "Wed 25 Nov  Juniper December shoot")
        await model.runSelectedCommand()
        // It can be changed here, so it opens as its form, not a card to click through.
        let opened = model.calendar.form?.editing
        #expect(opened?.title == "Juniper December shoot")
        #expect(model.calendar.selected == nil)
        #expect(opened.map { model.calendar.contains($0.start) } == true)
        model.openCommandBar()
        model.commandQuery = "gym"
        #expect(model.commandItems.filter { if case .openEvent = $0.action { true } else { false } }.count == 5, "five at most")
    }

    @Test func mailItemsSwitchSidesAndCalendarItemsStayOnTheirs() async {
        let (model, _, _) = await makeModel()
        model.openCommandBar()
        #expect(model.commandItems.contains { $0.label == "Show calendar" && $0.hint == "⌘2" })
        #expect(model.commandItems.contains { $0.label == "Keys" && $0.hint == "?" })
        model.commandQuery = "show calendar"
        await model.runSelectedCommand()
        #expect(model.mode == .calendar)
        model.openCommandBar()
        model.commandQuery = "show mail"
        await model.runSelectedCommand()
        #expect(model.mode == .mail)
        // A calendar action from mail brings the calendar forward; refreshing stays put.
        await model.run(AppModel.CommandItem(id: "t", label: "Today", hint: "T", action: .today, search: ""))
        #expect(model.mode == .calendar)
        await model.run(AppModel.CommandItem(id: "r", label: "Refresh", hint: "", action: .refresh, search: ""))
        #expect(model.mode == .calendar)
    }

    @Test func commandKWorksOnTheCalendarAndHidingACalendarComesBack() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        #expect(model.handle(.commandK, typing: false))
        model.commandQuery = "hide northfield"
        await model.runSelectedCommand()
        #expect(model.calendar.isHidden(SampleCalendarSource.uni))
        model.openCommandBar()
        #expect(model.commandItems.contains { $0.label == "Show Northfield" })
    }
}

// MARK: - Menus, Command-F and the key sheet

@MainActor
@Suite struct MenusAndKeys {
    @Test func questionMarkOpensTheKeySheetAndEscClosesIt() async {
        let (model, _, _) = await makeModel()
        #expect(model.handle(.question, typing: false))
        #expect(model.keysOpen)
        #expect(model.handle(.escape, typing: false))
        #expect(!model.keysOpen)
        #expect(model.handle(.question, typing: false))
        #expect(model.handle(.question, typing: false), "? again closes it")
        #expect(!model.keysOpen)
        #expect(!model.handle(.question, typing: true), "a ? typed into a field is the field's")
        model.show(.calendar)
        #expect(model.handle(.question, typing: false))
        #expect(model.keyContext == .calendar)
        model.openCommandBar()
        await model.run(AppModel.CommandItem(id: "keys", label: "Keys", hint: "?", action: .keys, search: ""))
        #expect(!model.keysOpen, "the Keys entry toggles it too")
    }

    @Test func nothingAppliesWithNothingOpen() async {
        let (model, _, _) = await makeModel()
        #expect(!model.canReply && !model.canForward && !model.canMakeTaskNow && !model.canAddToCalendar)
        #expect(!model.canArchive && !model.canSnooze && !model.canStar && !model.canMarkUnread && !model.canMoveToInbox && !model.canOpenInWeb)
        model.open(nadia)
        #expect(model.canReply && model.canForward && model.canMakeTaskNow && model.canArchive && model.canStar && model.canMarkUnread && model.canOpenInWeb)
        #expect(!model.canMoveToInbox, "it is in the inbox")
        model.startDraft()
        #expect(!model.canReply && !model.canArchive, "not while the reply pane is open")
        model.closePane()
        model.show(.calendar)
        #expect(!model.canReply && !model.canStar, "the mail items don't act on the calendar side")
    }

    @Test func commandFSearchesTheListOrFindsEvents() async {
        let (model, _, _) = await makeModel()
        let before = model.searchFocusTick
        #expect(model.handle(.commandF, typing: true))
        #expect(model.searchFocusTick == before + 1)
        model.show(.calendar)
        #expect(model.handle(.commandF, typing: false))
        #expect(model.commandOpen, "on the calendar it opens the bar, which finds events")
    }

    /// Keys that do the same thing share one row, so the sheet never says the same thing twice.
    @Test func theKeySheetSaysEachThingOnce() {
        for context in KeyContext.allCases {
            let words = KeyHelp.sections(for: context).flatMap(\.rows).map(\.words)
            #expect(words.count == Set(words).count, "\(context) repeats a row")
        }
    }

    /// Every key the app answers in a context is in the key sheet for that context, so the sheet never leaves one out.
    @Test func theKeySheetListsEveryKeyTheAppAnswers() async {
        for context in KeyContext.allCases {
            let listed = Set(KeyHelp.sections(for: context).flatMap(\.rows).flatMap(\.keys).map { "\($0)" })
            for key in AppModel.Key.allCases {
                let (model, _, _) = await makeModel()
                switch context {
                case .home: model.show(.home)
                case .mailList: model.moveSelection(by: 1)
                case .openEmail: model.open(nadia)
                case .replyPane: model.open(nadia); model.startDraft(); model.draft.text = "Hi Nadia, yes."
                case .compose: model.startCompose()
                case .calendar:
                    model.show(.calendar)
                    model.calendar.selected = model.calendar.events.first { $0.title == "Juniper December shoot" }
                case .tasks:
                    model.show(.tasks)
                }
                #expect(model.keyContext == context)
                let used = model.handle(key, typing: false)
                if used { #expect(listed.contains("\(key)"), "\(key) works in \(context) but the key sheet doesn't say so") }
            }
        }
    }
}

// MARK: - Toasts

@MainActor
@Suite struct ToastStack {
    @Test func aQuietToastNeverWipesAnUndo() async {
        let (model, _, _) = await makeModel()
        var undone = 0
        model.showToast("Archived Nadia", action: "Undo", duration: .seconds(5)) { undone += 1 }
        model.showToast("Back in your inbox")
        #expect(model.shownToasts.map(\.text) == ["Back in your inbox", "Archived Nadia"], "the model lists the newest first; the view draws it nearest the bottom")
        model.showToast("Sent to Maren")
        #expect(model.toasts.map(\.text) == ["Archived Nadia", "Sent to Maren"], "a quiet one takes the last quiet one's place")
        #expect(model.handle(.commandZ, typing: false))
        #expect(undone == 1)
        #expect(!model.handle(.commandZ, typing: false), "it runs once")
    }

    @Test func commandZRunsTheNewestUndo() async {
        let (model, _, _) = await makeModel()
        var ran: [String] = []
        model.showToast("First", action: "Undo", duration: .seconds(5)) { ran.append("first") }
        model.showToast("Second", action: "Undo", duration: .seconds(5)) { ran.append("second") }
        model.runToastAction()
        #expect(ran == ["second"])
        model.runToastAction()
        #expect(ran == ["second", "first"], "the older Undo was kept")
    }

    @Test func twoArchivesMergeAndOneUndoBringsBothBack() async {
        let (model, spy, _) = await makeModel()
        model.archiveGrace = .seconds(5)
        await model.archive(maren)
        await model.archive(kofi)
        #expect(model.toasts.filter { $0.action != nil }.map(\.text) == ["2 archived"], "one toast for both")
        #expect(!model.navigable.contains { $0.id == maren || $0.id == kofi })
        #expect(model.handle(.commandZ, typing: false))
        #expect(model.navigable.contains { $0.id == maren } && model.navigable.contains { $0.id == kofi })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(spy.count("archive") == 0)
    }

    @Test func eachToastGoesAtItsOwnTime() async {
        let (model, _, _) = await makeModel()
        model.showToast("Slow", action: "Undo", duration: .milliseconds(1200)) {}
        model.showToast("Quick", duration: .milliseconds(80))
        #expect(await waitFor { model.toasts.map(\.text) == ["Slow"] })
        #expect(await waitFor { model.toasts.isEmpty })
    }

    @Test func twoCalendarDeletesKeepBothUndos() async {
        let (model, _, source) = await makeModel()
        model.calendar.deleteGrace = .seconds(5)
        model.show(.calendar)
        let shoot = model.calendar.events.first { $0.title == "Juniper December shoot" }!
        let lunch = model.calendar.events.first { $0.title == "Family lunch" }!
        model.calendar.delete(shoot)
        model.calendar.delete(lunch)
        #expect(model.toasts.filter { $0.action == "Undo" }.count == 2)
        model.runToastAction()
        model.runToastAction()
        #expect(model.calendar.events.contains { $0.id == shoot.id } && model.calendar.events.contains { $0.id == lunch.id })
        let left = try? await source.events(in: [SampleCalendarSource.personal, SampleCalendarSource.freelance], from: day(23, 11), to: day(7, 12))
        #expect(left?.contains { $0.id == shoot.id } == true)
    }
}

// MARK: - Remembered state and kept drafts

/// A throwaway defaults suite; `forget` removes it and its file afterwards.
private func freshDefaults() -> UserDefaults {
    let name = "woozy-mail-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.set(name, forKey: "tests.suiteName")
    return defaults
}
private func forget(_ defaults: UserDefaults) {
    guard let name = defaults.string(forKey: "tests.suiteName") else { return }
    defaults.removePersistentDomain(forName: name)
    let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(name).plist")
    try? FileManager.default.removeItem(at: file)
}
private func tempStore() -> DraftStore {
    DraftStore.inFolder(FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-drafts-\(UUID().uuidString)"))
}

@MainActor
@Suite struct RememberedState {
    /// The side is saved but no longer comes back: the owner wants every launch to open on Home.
    @Test func theFilterFoldAndPeriodComeBackButNotTheSide() async {
        let defaults = freshDefaults()
        defer { forget(defaults) }
        let (first, _, _) = await makeModel(defaults: defaults)
        first.filter = .starred
        first.toggleBulk()
        first.calendar.setSpan(.month)
        first.calendar.step(1)
        first.show(.calendar)
        let period = first.calendar.periodStart
        let saved = AppState.load(from: defaults)
        #expect(saved?.mode == "calendar" && saved?.filter == "Starred" && saved?.bulkOpen == true && saved?.span == "month")

        let (second, _, _) = await makeModel(defaults: defaults)
        second.restoreState()
        #expect(second.mode == .mail, "restoring never changes the side; the launch puts it on Home")
        #expect(second.filter == .starred)
        #expect(second.bulkOpen)
        #expect(second.calendar.span == .month)
        #expect(second.calendar.periodStart == period, "December, as it was left")
    }

    @Test func aPeriodOlderThanTwelveHoursOpensOnToday() async {
        let defaults = freshDefaults()
        defer { forget(defaults) }
        let (first, _, _) = await makeModel(defaults: defaults)
        first.show(.calendar)
        first.calendar.step(2)
        first.rememberState()
        let state = AppState.load(from: defaults)!
        #expect(state.period(now: snapshotNow.addingTimeInterval(11 * 3600)) == state.periodStart)
        #expect(state.period(now: snapshotNow.addingTimeInterval(13 * 3600)) == nil)
        let later = snapshotNow.addingTimeInterval(13 * 3600)
        let (second, _, _) = await makeModel(defaults: defaults, clock: { later })
        second.restoreState()
        #expect(second.mode != .calendar, "the side no longer comes back")
        #expect(second.calendar.showsToday)
    }

    @Test func nothingIsRememberedWithoutDefaults() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        model.restoreState()
        #expect(model.stateDefaults == nil)
    }
}

@MainActor
@Suite struct KeptDrafts {
    @Test func theFileRoundTrips() {
        let store = tempStore()
        var drafts = SavedDrafts()
        drafts.replies[nadia] = .init(text: "Hi Nadia, Friday works.", replyAll: false, files: [])
        drafts.newEmail = .init(accountID: "a", to: "maren@fernhillearlylearning.example", cc: "", bcc: "x@y.example", showsCc: false, showsBcc: true,
                                subject: "Install", body: "Hi Maren", line: "", files: [])
        store.save(drafts)
        #expect(store.load() == drafts)
        let mode = (try? FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int) ?? 0
        #expect(mode == 0o600, "only the user can read it")
        store.save(SavedDrafts())
        #expect(!FileManager.default.fileExists(atPath: store.url.path), "nothing kept, no file")
    }

    @Test func aReplyAndANewEmailSurviveARelaunch() async {
        let store = tempStore()
        let (first, _, _) = await makeModel(drafts: store)
        first.open(nadia)
        first.startDraft()
        first.draft.text = "Hi Nadia, Friday works."
        first.draft.replyAll = false
        first.startCompose()
        first.compose.to = "maren@fernhillearlylearning.example"
        first.compose.subject = "Install date"
        first.saveDraftsNow()

        let (second, _, _) = await makeModel(drafts: store)
        #expect(second.hasKeptDraft(nadia))
        #expect(second.compose.subject == "Install date" && !second.compose.isOpen, "kept, closed, until New email")
        second.open(nadia)
        second.startDraft()
        #expect(second.draft.text == "Hi Nadia, Friday works.")
        #expect(!second.draft.replyAll)
        second.openCommandBar()
        #expect(second.commandItems.contains { $0.label == "Go on with your new email" })
    }

    @Test func typingIsSavedAfterAPauseAndSendingRemovesIt() async {
        let store = tempStore()
        let (model, spy, _) = await makeModel(drafts: store)
        model.draftSaveDelay = .milliseconds(30)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, yes."
        #expect(await waitFor { store.load()?.replies[nadia]?.text == "Hi Nadia, yes." })
        await model.sendReply()
        #expect(spy.count("send") == 1)
        #expect(await waitFor { store.load() == nil }, "a sent reply is no longer kept")
    }

    @Test func aRowWithAKeptReplySaysSoAndTheBarOffersIt() async {
        let (model, _, _) = await makeModel()
        model.open(maren)
        model.startDraft()
        model.draft.text = "Hi Maren, approved."
        model.back()
        #expect(model.hasKeptDraft(maren))
        model.openCommandBar()
        let item = model.commandItems.first { $0.label == "Go on with your reply to Maren" }
        #expect(item != nil)
        await model.run(item!)
        #expect(model.screen == .email(maren) && model.pane == .draft && model.draft.text == "Hi Maren, approved.")
    }

    @Test func theEventFormSurvivesGoingToMailAndBack() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        model.calendar.openNew()
        model.calendar.form?.title = "Fernhill call"
        model.show(.mail)
        #expect(model.calendar.form?.title == "Fernhill call")
        model.newEvent()
        #expect(model.calendar.form?.title == "Fernhill call", "New event shows the one being filled in")
        model.show(.mail)
        model.show(.calendar)
        #expect(model.calendar.form?.title == "Fernhill call")
    }
}

// MARK: - Undo send and quitting

@MainActor
@Suite struct UndoSend {
    @Test func sendWaitsOutTheHold() async {
        let (model, spy, _) = await makeModel()
        model.sendHold = .milliseconds(150)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia,\n\nYes.\n\nCheers,\nAlex C"
        await model.sendReply()
        #expect(model.pane == .none, "the pane closes at once")
        #expect(spy.count("send") == 0, "nothing goes during the hold")
        #expect(model.toast?.text == "Sending to Nadia" && model.toast?.action == "Undo" && model.toast?.countdown == true)
        #expect(await waitFor { spy.count("send") == 1 })
        #expect(await waitFor { model.toast?.text == "Sent to Nadia. Remind me if no reply?" })
    }

    @Test func undoSendsNothingAndBringsTheReplyBack() async {
        let (model, spy, _) = await makeModel()
        model.sendHold = .milliseconds(300)
        model.open(maren)
        model.startDraft()
        model.draft.text = "Hi Maren, approved."
        model.draft.replyAll = false
        await model.sendReply()
        model.open(nadia)
        #expect(model.handle(.commandZ, typing: false))
        #expect(model.screen == .email(maren) && model.pane == .draft)
        #expect(model.draft.text == "Hi Maren, approved.")
        #expect(!model.draft.replyAll, "who it goes to is kept too")
        try? await Task.sleep(for: .milliseconds(400))
        #expect(spy.count("send") == 0)
    }

    @Test func aNewEmailIsHeldAndUndoReopensIt() async {
        let (model, spy, _) = await makeModel()
        model.sendHold = .milliseconds(300)
        model.startCompose()
        #expect(await waitFor { !model.compose.accountID.isEmpty })
        model.compose.to = "maren@fernhillearlylearning.example"
        model.compose.subject = "Install date"
        model.compose.body = "Hi Maren, which day?"
        await model.compose.send()
        #expect(!model.compose.isOpen && spy.count("sendNew") == 0)
        #expect(model.toast?.text == "Sending to maren@fernhillearlylearning.example")
        model.runToastAction()
        #expect(model.compose.isOpen && model.compose.subject == "Install date" && model.compose.body == "Hi Maren, which day?")
        try? await Task.sleep(for: .milliseconds(400))
        #expect(spy.count("sendNew") == 0)
    }

    @Test func flushSendsAtOnceAndCommitsWhatIsWaiting() async {
        let (model, spy, _) = await makeModel()
        model.sendHold = .seconds(60)
        model.archiveGrace = .seconds(60)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, yes."
        await model.sendReply()
        model.startCompose()
        #expect(await waitFor { !model.compose.accountID.isEmpty })
        model.compose.to = "maren@fernhillearlylearning.example"
        model.compose.subject = "Install date"
        model.compose.body = "Hi Maren, which day?"
        await model.compose.send()
        await model.archive(kofi)
        await model.archiveAllBulk()
        #expect(model.hasPending)
        #expect(spy.count("send") == 0 && spy.count("sendNew") == 0 && spy.count("archive") == 0)
        await model.flushPending()
        #expect(spy.count("send") == 1 && spy.count("sendNew") == 1)
        #expect(spy.count("archive") == 15, "the one archive and the 14 receipts")
        #expect(!model.hasPending)
        #expect(!model.canRunToast, "no Undo is left for something already done")
    }

    @Test func aHeldSendThatFailsComesBackWithItsWords() async {
        let (model, spy, _) = await makeModel()
        model.sendHold = .milliseconds(40)
        spy.inner.sendFailure = "Gmail timed out."
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, yes."
        await model.sendReply()
        #expect(await waitFor { model.pane == .draft })
        #expect(model.draft.text == "Hi Nadia, yes.")
        #expect(model.draft.error?.contains("Gmail timed out.") == true)
    }

    @Test func offlineSendKeepsTheReplyAndSendsNothing() async {
        let (model, spy, _) = await makeModel()
        model.isOffline = true
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, yes."
        await model.sendReply()
        #expect(spy.count("send") == 0)
        #expect(model.pane == .draft && model.draft.text == "Hi Nadia, yes.")
        #expect(model.draft.error == "You are offline. Your reply is kept.")
        #expect(model.hasKeptDraft(nadia))
        #expect(model.status.first?.text == "Offline. Showing mail from 2:10 pm.")
    }

    @Test func calendarFlushCommitsADeleteAndAMove() async {
        let source = SampleCalendarSource(now: snapshotNow)
        let calendar = CalendarModel(source: source, clock: { snapshotNow })
        await calendar.refresh()
        calendar.deleteGrace = .seconds(60)
        let lunch = calendar.events.first { $0.title == "Family lunch" }!
        let cookout = calendar.events.first { $0.title == "Cookout" }!
        calendar.delete(lunch)
        #expect(calendar.hasPending)
        let moving = Task { await calendar.move(cookout, start: cookout.start.addingTimeInterval(3600), end: cookout.end.addingTimeInterval(3600)) }
        await calendar.flushPending()
        _ = await moving.value
        #expect(!calendar.hasPending)
        let stored = try! await source.events(in: [SampleCalendarSource.personal], from: day(23, 11), to: day(30, 11))
        #expect(!stored.contains { $0.id == lunch.id }, "the delete reached the calendar")
        #expect(stored.first { $0.id == cookout.id }?.start == cookout.start.addingTimeInterval(3600))
    }

    @Test func aSecondNewEmailDuringTheHoldSendsBoth() async {
        let (model, spy, _) = await makeModel()
        model.sendHold = .milliseconds(300)
        for subject in ["First", "Second"] {
            model.startCompose()
            #expect(await waitFor { !model.compose.accountID.isEmpty })
            model.compose.to = "maren@fernhillearlylearning.example"
            model.compose.subject = subject
            model.compose.body = "Hi Maren."
            await model.compose.send()
        }
        #expect(spy.count("sendNew") == 1, "the first went when the second was sent")
        #expect(await waitFor { spy.count("sendNew") == 2 })
        #expect(spy.inner.sentNew.map(\.subject) == ["First", "Second"])
        try? await Task.sleep(for: .milliseconds(350))
        #expect(spy.count("sendNew") == 2, "neither went twice")
    }

    @Test func quitWaitsNoLongerThanItsCapAndKeepsWhatHasNotGone() async {
        let (model, spy, _) = await makeModel()
        model.sendHold = .seconds(60)
        spy.inner.sendDelay = .seconds(5)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, yes."
        await model.sendReply()
        let clock = ContinuousClock()
        let started = clock.now
        await AppModel.run(within: .milliseconds(100)) { await model.flushPending() }
        #expect(clock.now - started < .seconds(3))
        #expect(model.unsentDrafts.replies[nadia]?.text == "Hi Nadia, yes.", "a send still on its way is kept for the drafts file")
    }

    @Test func closingTheWindowDoesNotQuit() {
        #expect(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared) == false)
    }

    @MainActor @Test func aDockClickBringsTheClosedWindowBack() {
        let kept = AppDelegate.reopen
        defer { AppDelegate.reopen = kept }
        var opened = 0
        AppDelegate.reopen = { opened += 1 }
        let delegate = AppDelegate()
        #expect(delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: true))
        #expect(opened == 0, "a window on show is left as it is")
        #expect(!delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false), "handled here")
        #expect(opened == 1, "the closed window opens again")
    }
}

// MARK: - Plain words and the badge

@Suite struct PlainWords {
    private func row(brief: Bool = false) -> InboxRow {
        let message = MailMessage(id: "m1", threadID: "t", from: MailAddress(name: "Sam", email: "sam@example.com"), subject: "S", date: snapshotNow, bodyText: "x")
        return InboxRow(thread: MailThread(id: "t", accountID: "me@example.com", subject: "S", messages: [message]),
                        account: MailAccount(email: "me@example.com", kind: .gmail, label: "Personal"))
    }

    @Test func theReaderOnThisMacIsNeverCalledClaude() {
        let engines: [EngineStatus] = [.ready, .signedOut(fix: "claude auth login"), .missing, .failing(message: "The model is off.")]
        for engine in engines {
            for text in statusItems(InboxSnapshot(engine: engine), now: snapshotNow, reader: .onDevice).map(\.text) + [noBriefWords(row(), engine: engine, reader: .onDevice)] {
                #expect(!text.contains("Claude"), "\(text)")
            }
        }
        #expect(noBriefWords(row(), engine: .signedOut(fix: "x"), reader: .claude).hasPrefix("Claude is signed out"))
        #expect(noBriefWords(row(), engine: .missing, reader: .onDevice) == "Mail can't be read on this Mac right now, so there is no brief. You can still reply and make a task.")
        #expect(Words.readerName(.onDevice) == "the reader on this Mac")
    }

    @Test func lastCheckedWordsTurnAmberAfterFifteenMinutes() {
        let now = snapshotNow
        #expect(Words.lastChecked(now.addingTimeInterval(-20), now: now) == ("Last checked just now", false))
        #expect(Words.lastChecked(now.addingTimeInterval(-4 * 60), now: now) == ("Last checked 4 min ago", false))
        #expect(Words.lastChecked(now.addingTimeInterval(-15 * 60), now: now).late == false)
        #expect(Words.lastChecked(now.addingTimeInterval(-16 * 60), now: now) == ("Last checked 16 min ago", true))
        #expect(Words.lastChecked(now.addingTimeInterval(-130 * 60), now: now).text == "Last checked 2 h ago")
        #expect(Words.offline(since: LocalTime.calendar.date(bySettingHour: 9, minute: 40, second: 0, of: now), now: now) == "Offline. Showing mail from 9:40 am.")
    }

    @Test func theBadgeCountsUnreadMailThatNeedsYou() {
        let account = MailAccount(email: "me@example.com", kind: .gmail, label: "Personal")
        func make(_ id: String, kind: BriefKind?, unread: Bool, bulk: Bool = false) -> InboxRow {
            let message = MailMessage(id: "\(id)-1", threadID: id, from: MailAddress(name: "Sam", email: "sam@example.com"), subject: "S", date: snapshotNow, bodyText: "x")
            let thread = MailThread(id: id, accountID: account.id, subject: "S", messages: [message], isUnread: unread, isBulk: bulk)
            let brief = kind.map { Brief(threadKey: thread.key, messageID: "\(id)-1", kind: $0, ask: "a", want: "w", task: SuggestedTask(title: "t"), generatedAt: snapshotNow) }
            return InboxRow(thread: thread, account: account, brief: brief)
        }
        #expect(Badge.label(for: InboxSnapshot()) == nil)
        let rows = [make("a", kind: .needsYou, unread: true), make("b", kind: .needsYou, unread: false), make("c", kind: .fyi, unread: true),
                    make("d", kind: nil, unread: true), make("e", kind: .needsYou, unread: true, bulk: true), make("f", kind: .needsYou, unread: true)]
        #expect(Badge.label(for: InboxSnapshot(rows: rows)) == "2")
    }
}

// MARK: - New events: repeat, alert, Meet, free and Join

@MainActor
@Suite struct EventExtras {
    @Test func repeatAndMeetAreOfferedForNewEventsOnly() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        model.calendar.openNew()
        #expect(model.calendar.form?.offersRepeat == true && model.calendar.form?.offersMeet == true)
        model.calendar.closeForm()
        let shoot = model.calendar.events.first { $0.title == "Juniper December shoot" }!
        model.calendar.openEdit(shoot)
        #expect(model.calendar.form?.offersRepeat == false, "a change goes to one occurrence, so no rule")
        #expect(model.calendar.form?.offersMeet == false)
    }

    @Test func aNewEventKeepsWhatTheFormSaid() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        model.calendar.openNew()
        model.calendar.form?.title = "Fernhill call"
        model.calendar.form?.repeatRule = .weekly
        model.calendar.form?.reminder = .tenMinutes
        #expect(model.calendar.form?.isDirty == true, "the new rows count as changes")
        model.calendar.form?.withMeet = true
        model.calendar.form?.showAsFree = true
        await model.calendar.save()
        let made = model.calendar.events.first { $0.title == "Fernhill call" }
        #expect(made?.isRecurring == true && made?.isFree == true && made?.meetingURL != nil)
    }

    @Test func joinOpensTheCallAndIsOfferedNearItsTime() async {
        let (model, _, _) = await makeModel()
        var opened: [URL] = []
        model.openURL = { opened.append($0) }
        let playtest = model.calendar.events.first { $0.title == "Tidepool playtest with Kofi and Marek" }!
        #expect(playtest.meetingURL?.host == "meet.google.com")
        #expect(!CalendarModel.joinable(playtest, now: snapshotNow), "4 pm is not near 2:10 pm")
        #expect(CalendarModel.joinable(playtest, now: playtest.start.addingTimeInterval(-300)))
        #expect(!CalendarModel.joinable(playtest, now: playtest.end))
        model.openURL(playtest.meetingURL!)
        #expect(opened == [playtest.meetingURL!])
    }
}

// MARK: - Reading to the newest message and moving on

@MainActor
@Suite struct ReadingFlow {
    @Test func theNextOneThatNeedsYouIsInOrderAndWraps() async {
        let (model, _, _) = await makeModel()
        #expect(model.allGroups.need.map(\.id) == [nadia, maren, kofi])
        #expect(model.nextNeeding(after: nil) == nadia, "from the list, the first")
        #expect(model.nextNeeding(after: nadia) == maren)
        #expect(model.nextNeeding(after: kofi) == nadia, "it wraps to the top")
        #expect(model.nextNeeding(after: jonah) == nadia, "a row outside Needs you starts from the top")
        model.open(maren)  // Opening marks it read.
        #expect(model.nextNeeding(after: nadia) == kofi, "read rows are skipped")
        #expect(model.nextNeeding(after: maren) == kofi)
        model.open(kofi)
        model.open(nadia)
        #expect(model.nextNeeding(after: nadia) == nil, "none left that are unread")
        #expect(!model.handle(.n, typing: false), "N does nothing then")
    }

    @Test func nOpensTheNextAndTheSendLineOffersIt() async {
        let (model, _, _) = await makeModel()
        model.open(nadia)
        #expect(model.handle(.n, typing: false))
        #expect(model.screen == .email(maren))
        model.startDraft()
        model.draft.text = "Hi Maren, approved."
        #expect(!model.handle(.n, typing: false), "not while the reply pane is open")
        var released = 0
        model.releaseFocus = { released += 1 }
        await model.sendReply()
        #expect(model.nextPromptKey == maren && model.nextNeedingName == "Kofi")
        #expect(released == 1, "the keys go back to the window after Send")
        model.back()
        #expect(model.handle(.n, typing: false))
        #expect(model.screen == .email(kofi))
        await model.archive()
        #expect(released == 2, "and after Archive")
    }

    @Test func aFiveMessageThreadFoldsToItsLastTwo() async {
        let (model, _, _) = await makeModel()
        let thread = model.row(jonah)!.thread
        #expect(thread.messages.count == 5)
        let lines = ThreadFold.folded(thread.messages, unfolded: [])
        #expect(lines.filter { !$0.folded }.map(\.message.id) == Array(thread.messages.suffix(2).map(\.id)))
        #expect(lines.filter(\.folded).count == 3)
        #expect(ThreadFold.folded(thread.messages, unfolded: [thread.messages[1].id]).filter { !$0.folded }.count == 3, "a click opens one")
        model.unfoldAll(model.row(jonah)!)
        #expect(ThreadFold.folded(thread.messages, unfolded: model.unfoldedMessages).allSatisfy { !$0.folded })
        #expect(ThreadFold.folded(Array(thread.messages.prefix(2)), unfolded: []).allSatisfy { !$0.folded }, "two messages never fold")
        #expect(ThreadFold.firstSentence("Hey Jonah,\n\nCan you send the photos? Wide shots work best.") == "Can you send the photos?")
        #expect(freshBrief(model.row(jonah)!) != nil, "the brief still describes the newest message")
    }

    @Test func aThreadThatNearlyFitsOpensAtItsTop() {
        #expect(!ThreadFold.opensOnNewest(newestTop: 640, visibleHeight: 1100), "the newest shows in full from the top: stay at the brief")
        #expect(!ThreadFold.opensOnNewest(newestTop: 900, visibleHeight: 1100), "most of it shows: stay at the brief")
        #expect(ThreadFold.opensOnNewest(newestTop: 1000, visibleHeight: 1100), "only a sliver would show: open on it")
        #expect(ThreadFold.opensOnNewest(newestTop: 2400, visibleHeight: 900), "far below: open on it")
        #expect(!ThreadFold.opensOnNewest(newestTop: 2400, visibleHeight: 0), "not laid out yet: wait")
    }
}
