// Tests the mail-by-hand flows in AppModel on sample mail: every filter, star and unread keys, search of all mail and Sent, who a reply goes to, Forward, files and the missed-attachment check, snooze with Undo, and the snooze times.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
private func makeModel(searchDelay: Duration = .zero) -> (AppModel, SpyService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: searchDelay)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.apply(sample.current)
    return (model, spy)
}

@MainActor
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let maren = "\(SampleMailService.freelance.id)/fernhill"
private let jonah = "\(SampleMailService.personal.id)/jonah"
private let kofi = "\(SampleMailService.personal.id)/kofi"
private let canva = "\(SampleMailService.personal.id)/bulk-0"

@MainActor
@Suite struct MailByHandFlows {
    @Test func everyFilterListsWhatItSays() async {
        let (model, spy) = makeModel()
        model.filter = .unread
        #expect(Set(model.navigable.map(\.id)) == [nadia, maren, kofi])
        model.filter = .starred
        await model.loadArchived()
        #expect(model.navigable.map(\.id) == [jonah])
        #expect(model.filter.heading == "Starred")
        model.filter = .snoozed
        #expect(model.navigable.isEmpty)
        model.filter = .sent
        #expect(await waitFor { model.sentState == .done })
        #expect(model.navigable.map(\.thread.subject) == ["Invoice 0151, rebrand stage 2", "Re: November posts", "Saltline homepage first look"])
        #expect(spy.count("search") >= 1)
        model.filter = .archived
        await model.loadArchived()
        #expect(model.navigable.isEmpty)
        model.filter = .all
        #expect(model.navigable.first?.id == nadia)
    }

    @Test func sStarsAndUnstarsTheOpenEmail() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        model.handle(.s, typing: false)
        #expect(await waitFor { model.row(nadia)?.thread.isStarred == true })
        model.apply(spy.inner.current)
        #expect(model.row(nadia)?.thread.isStarred == true)
        model.handle(.s, typing: false)
        #expect(await waitFor { model.row(nadia)?.thread.isStarred == false })
        #expect(spy.count("setStarred") == 2)
        model.handle(.s, typing: true)
        #expect(spy.count("setStarred") == 2, "a letter typed into a field is not a key for the app")
    }

    @Test func aRefusedStarIsPutBackAndSaid() async {
        let (model, spy) = makeModel()
        spy.inner.changeFailure = "boom"
        await model.toggleStar(nadia)
        #expect(model.row(nadia)?.thread.isStarred == false)
        #expect(model.toast?.text == "Couldn't star it. Try again.")
    }

    @Test func uOnTheOpenEmailMarksItUnreadAndGoesBackToTheList() async {
        let (model, spy) = makeModel()
        model.open(jonah)
        #expect(model.row(jonah)?.thread.isUnread == false)
        model.handle(.u, typing: false)
        #expect(await waitFor { model.toast?.text == "Marked as unread" })
        #expect(spy.count("markUnread") == 1)
        #expect(model.screen == .inbox)
        #expect(model.row(jonah)?.thread.isUnread == true)
        model.apply(spy.inner.current)
        #expect(model.row(jonah)?.thread.isUnread == true)
    }

    @Test func keysOnTheListActOnlyOnAPickedRow() async {
        let (model, spy) = makeModel()
        model.handle(.s, typing: false)
        model.handle(.u, typing: false)
        _ = await waitFor { false }
        #expect(spy.count("setStarred") == 0 && spy.count("markUnread") == 0)
        model.handle(.j, typing: false)
        model.handle(.s, typing: false)
        #expect(await waitFor { spy.count("setStarred") == 1 })
    }

    @Test func aStarredReceiptIsNeverFolded() async {
        let (model, spy) = makeModel()
        #expect(model.groups.bulk.count == 14)
        await model.toggleStar(canva)
        model.apply(spy.inner.current)
        #expect(model.groups.bulk.count == 13)
        #expect((model.groups.main + model.groups.fyi).contains { $0.id == canva })
        #expect(model.sublineText.contains("13 you can ignore"), "the headline agrees with the list")
    }

    @Test func returnSearchesAllMailAndResultsLeaveOutWhatTheListShows() async {
        let (model, spy) = makeModel()
        model.listQuery = "proof"
        #expect(model.allMailState == .idle)
        model.submitSearch()
        #expect(await waitFor { model.allMailState == .done })
        #expect(spy.count("search") == 1)
        #expect(model.groups.navigable(bulkOpen: true).map(\.id) == [maren])
        #expect(!model.allMailResults.contains { $0.id == maren }, "Maren's email is already in the list above")
        model.listQuery = "invoice"
        #expect(model.allMailState == .idle, "new words wait for their own search")
        model.submitSearch()
        #expect(await waitFor { model.allMailState == .done })
        #expect(model.allMailResults.map(\.thread.subject).contains("Invoice 0142 paid"))
        // A result opens like archived mail.
        let old = "\(SampleMailService.freelance.id)/old-invoice"
        model.open(old)
        #expect(model.openRow?.id == old)
        #expect(model.isArchived(old))
        model.escape()
        model.escape()
        #expect(model.listQuery.isEmpty && model.searchResults.isEmpty && model.allMailState == .idle)
    }

    @Test func aSecondSearchCallsOffTheFirst() async {
        let (model, _) = makeModel(searchDelay: .milliseconds(150))
        model.listQuery = "invoice"
        model.searchAllMail()
        let first = model.searchTask
        model.listQuery = "october"
        model.searchAllMail()
        await first?.value
        await model.searchTask?.value
        #expect(model.searchedQuery == "october")
        #expect(model.searchResults.map(\.thread.subject) == ["October posts sign-off"])
    }

    @Test func aNewEmailShowsInSentAtOnce() async {
        let (model, spy) = makeModel()
        model.startCompose()
        #expect(await waitFor { !model.compose.accountID.isEmpty })
        model.compose.to = "kofi@tidepool.example"
        model.compose.subject = "Shop icon"
        model.compose.body = "Going with A."
        await model.compose.send()
        #expect(spy.count("sendNew") == 1)
        #expect(await waitFor { model.sentRows.first?.thread.subject == "Shop icon" })
        model.filter = .sent
        #expect(await waitFor { model.sentState == .done })
        #expect(model.navigable.first?.thread.subject == "Shop icon")
    }

    @Test func theReplyPaneSaysWhoAndCarriesTheChoice() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        model.startDraft()
        let solo = model.replyWords(model.row(nadia)!)
        #expect(solo.line == "To Nadia" && !solo.others && solo.sendTo == "Nadia")
        model.closePane()

        model.open(maren)
        model.startDraft()
        let group = model.replyWords(model.row(maren)!)
        #expect(group.line == "To Maren  Cc Priya" && group.others && group.sender == "Maren")
        model.draft.replyAll = false
        #expect(model.replyWords(model.row(maren)!).line == "To Maren")
        model.draft.text = "Approved."
        await model.sendReply()
        #expect(spy.count("send") == 1)
        #expect(spy.inner.sentReplies.last?.replyAll == false)
    }

    @Test func theReplyChoiceIsKeptWithAParkedDraft() async {
        let (model, _) = makeModel()
        model.open(maren)
        model.startDraft()
        model.draft.replyAll = false
        model.draft.text = "Half written"
        model.closePane()
        model.startDraft()
        #expect(model.draft.replyAll == false && model.draft.text == "Half written")
    }

    @Test func fOpensForwardWithItsFilesAndSendFetchesThem() async {
        let (model, spy) = makeModel()
        model.open(maren)
        model.handle(.f, typing: false)
        #expect(model.compose.isOpen)
        #expect(model.compose.isForward)
        #expect(model.compose.subject == "Fwd: Signage proof v2")
        #expect(model.compose.to.isEmpty)
        #expect(model.compose.body.hasPrefix("\n\n---------- Forwarded message ---------\nFrom: Maren <maren@fernhillearlylearning.example>"))
        #expect(model.compose.files.map(\.name) == ["Fernhill signage proof v2.pdf", "Front elevation.jpg"])
        #expect(spy.count("attachment") == 0, "nothing is fetched before Send")
        #expect(await waitFor { !model.compose.accountID.isEmpty })
        model.compose.to = "kofi@tidepool.example"
        await model.compose.send()
        #expect(spy.count("attachment") == 2)
        #expect(spy.count("sendNew") == 1)
        #expect(spy.inner.sentNew.last?.attachments.count == 2)
        #expect(spy.inner.sentNew.last?.subject == "Fwd: Signage proof v2")
    }

    @Test func aMentionedButMissingFileStopsSendOnce() async {
        let (model, spy) = makeModel()
        model.startCompose()
        #expect(await waitFor { !model.compose.accountID.isEmpty })
        model.compose.to = "maren@fernhillearlylearning.example"
        model.compose.subject = "Invoice"
        model.compose.body = "Hi Maren,\n\nI've attached the invoice."
        await model.compose.send()
        #expect(model.compose.missingAttachment)
        #expect(spy.count("sendNew") == 0)
        await model.compose.sendAnyway()
        #expect(spy.count("sendNew") == 1)
        #expect(!model.compose.missingAttachment)

        model.open(nadia)
        model.startDraft()
        model.draft.text = "The drafts are attached."
        await model.sendReply()
        #expect(model.draft.missingAttachment)
        #expect(spy.count("send") == 0)
        await model.sendReplyAnyway()
        #expect(spy.count("send") == 1)
    }

    @Test func overTwentyFiveMegabytesCannotBeSent() async {
        let (model, _) = makeModel()
        model.startCompose()
        #expect(await waitFor { !model.compose.accountID.isEmpty })
        model.compose.to = "maren@fernhillearlylearning.example"
        model.compose.subject = "Files"
        model.compose.body = "Here they are."
        model.compose.files = [ComposeFile(id: "big", name: "big.zip", size: 26_000_000, source: .local(URL(fileURLWithPath: "/tmp/big.zip")))]
        #expect(!model.compose.canSend)
        #expect(model.compose.blocker == "Gmail may refuse more than 25 MB.")
        model.compose.files = [ComposeFile(id: "ok", name: "ok.zip", size: 21_000_000, source: .local(URL(fileURLWithPath: "/tmp/ok.zip")))]
        #expect(model.compose.canSend, "over 20 MB only warns")
    }

    @Test func snoozeHidesTheRowSelectsTheNextAndUndoBringsItBack() async {
        let (model, spy) = makeModel()
        model.open(maren)
        let tomorrow = SnoozeTimes.options(now: snapshotNow).first { $0.label == "Tomorrow morning" }!.date
        await model.snooze(until: tomorrow)
        #expect(model.openKey == kofi, "the next email opens, as after Archive")
        model.apply(spy.inner.current)
        #expect(!model.navigable.contains { $0.id == maren })
        #expect(model.toast?.text == "Snoozed until tomorrow 8 am")
        model.filter = .snoozed
        #expect(model.navigable.map(\.id) == [maren])
        model.filter = .all
        model.runToastAction()
        #expect(await waitFor { spy.count("unsnooze") == 1 })
        model.apply(spy.inner.current)
        #expect(await waitFor { model.openKey == maren })
        #expect(model.navigable.contains { $0.id == maren })
        #expect(spy.count("archive") == 0 && spy.count("markUnread") == 0)
    }

    @Test func aWokenRowLeadsItsGroupUnreadWithItsNote() async {
        let (model, spy) = makeModel()
        let northfield = "\(SampleMailService.northfield.id)/northfield-timetable"
        await model.snooze(until: snapshotNow.addingTimeInterval(-60), northfield)
        model.apply(spy.inner.current)
        #expect(model.groups.fyi.first?.id == northfield)
        #expect(model.row(northfield)?.thread.isUnread == true)
        #expect(model.snoozeState(northfield)?.woke == true)
        model.open(northfield)
        #expect(await waitFor { spy.inner.current.rows.first { $0.id == northfield }?.snooze == nil }, "opening it ends the snooze")
    }

    @Test func bOpensTheMenuAndReturnPicks() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        model.handle(.b, typing: false)
        #expect(model.snoozeMenuKey == nadia)
        model.handle(.down, typing: false)
        #expect(model.snoozeSelection == 1)
        model.handle(.escape, typing: false)
        #expect(model.snoozeMenuKey == nil && model.openKey == nadia, "Esc closes the menu first")
        model.handle(.b, typing: false)
        model.handle(.returnKey, typing: false)
        #expect(await waitFor { spy.count("snooze") == 1 })
        #expect(model.snoozeMenuKey == nil)
    }

    @Test func commandBarOffersTheNewActions() {
        let (model, _) = makeModel()
        model.open(nadia)
        model.openCommandBar()
        let ids = model.commandItems.map(\.id)
        for id in ["forward", "star", "unread", "snooze-Tomorrow morning", "filter-Starred", "filter-Sent"] { #expect(ids.contains(id), "\(id)") }
        model.commandQuery = "invoice"
        #expect(model.commandItems.last?.action == .searchAll("invoice"))
    }
}

@Suite struct SnoozeTimesTests {
    static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    static func read(_ now: Date) -> [String] {
        SnoozeTimes.options(now: now).map { "\($0.label) \(Words.weekday($0.date)) \(LocalTime.calendar.component(.day, from: $0.date)) \(Words.clock($0.date))" }
    }

    @Test func thursdayAfternoon() {
        #expect(Self.read(Self.at(26, 14, 10)) == ["Later today Thu 26 5 pm", "Tomorrow morning Fri 27 8 am", "This weekend Sat 28 9 am", "Next week Mon 30 8 am"])
    }

    @Test func fridayEvening() {
        #expect(Self.read(Self.at(27, 19)) == ["Tomorrow morning Sat 28 8 am", "This weekend Sat 28 9 am", "Next week Mon 30 8 am"])
    }

    @Test func saturdayHasNoWeekend() {
        #expect(Self.read(Self.at(28, 10, 40)) == ["Later today Sat 28 2 pm", "Tomorrow morning Sun 29 8 am", "Next week Mon 30 8 am"])
    }

    @Test func lateAtNight() {
        #expect(Self.read(Self.at(26, 23, 30)) == ["Tomorrow morning Fri 27 8 am", "This weekend Sat 28 9 am", "Next week Mon 30 8 am"])
        #expect(Self.read(Self.at(27, 1, 15)) == ["This morning Fri 27 8 am", "This weekend Sat 28 9 am", "Next week Mon 30 8 am"])
    }

    @Test func mondayNextWeekIsAWeekOn() {
        #expect(Self.read(Self.at(30, 9)).last == "Next week Mon 7 8 am")
    }

    @Test func words() {
        let now = Self.at(26, 14, 10)
        #expect(SnoozeTimes.words(Self.at(26, 17), now: now) == "5 pm today")
        #expect(SnoozeTimes.words(Self.at(27, 8), now: now) == "tomorrow 8 am")
        #expect(SnoozeTimes.words(Self.at(28, 9), now: now) == "Saturday 9 am")
        #expect(SnoozeTimes.words(Self.at(30, 8).addingTimeInterval(7 * 86_400), now: now) == "Mon 7 Dec, 8 am")
    }
}
