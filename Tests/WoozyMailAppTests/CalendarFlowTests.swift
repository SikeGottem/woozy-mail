// Tests the calendar's flows with fakes: one click makes an event, the calendar is never stale or silently empty, fetches ask for the period first, writes never vanish, and an email becomes an event prefilled.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

/// The sample calendar that remembers every range it was asked for, can hold the wide fetch until let go, and can make writes fail.
private final class RangeSource: CalendarSource, @unchecked Sendable {
    let inner = SampleCalendarSource(now: snapshotNow)
    private let lock = NSLock()
    private var asked: [(from: Date, to: Date)] = []
    private var held: CheckedContinuation<Void, Never>?
    private var holding = false
    private var failWrites = false

    struct Refused: LocalizedError { var errorDescription: String? { "Google said no." } }

    var ranges: [(from: Date, to: Date)] { lock.withLock { asked } }
    func holdWide() { lock.withLock { holding = true } }
    var isHolding: Bool { lock.withLock { held != nil } }
    func letGo() {
        let waiting = lock.withLock { holding = false; let w = held; held = nil; return w }
        waiting?.resume()
    }
    func failFetches(_ reason: String?) { inner.failFetches(reason) }
    func refuseWrites() { lock.withLock { failWrites = true } }

    func calendars() async throws -> [CalendarInfo] { try await inner.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        lock.withLock { asked.append((from, to)) }
        let wide = to.timeIntervalSince(from) > 40 * 86_400
        if wide, lock.withLock({ holding }) {
            await withCheckedContinuation { continuation in lock.withLock { held = continuation } }
        }
        return try await inner.events(in: calendars, from: from, to: to)
    }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent {
        if lock.withLock({ failWrites }) { throw Refused() }
        return try await inner.create(draft, in: calendar)
    }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { try await inner.update(event, to: draft) }
    func delete(_ event: CalendarEvent) async throws { try await inner.delete(event) }
}

@MainActor private final class Said {
    var texts: [String] = []
    var buttons: [String: () -> Void] = [:]
}

@MainActor
private func make(source: RangeSource = RangeSource(), clock: @escaping () -> Date = { snapshotNow }) async -> (CalendarModel, RangeSource, Said) {
    let model = CalendarModel(source: source, clock: clock)
    let said = Said()
    model.toast = { text, _, _, run in
        said.texts.append(text)
        if let run { said.buttons[text] = run }
    }
    await model.refresh()
    return (model, source, said)
}

@MainActor
private func waitUntil(_ done: @MainActor () -> Bool) async {
    for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
}

@MainActor
@Suite(.serialized) struct OneClickCreates {
    private let thursday = LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26))!

    @Test func oneClickOnEmptyTimeOpensTheFormAtThatHalfHour() async {
        let (model, _, _) = await make()
        let at = LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 30))!
        model.clickEmpty(day: thursday, at: at)
        #expect(model.form != nil, "the first click opens the form, with no second click to wait for")
        #expect(model.form?.start == at)
        #expect(model.focusDay == thursday)
    }

    @Test func aClickWhileAFormIsOpenOnlyClosesIt() async {
        let (model, _, _) = await make()
        let at = LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 30))!
        model.clickEmpty(day: thursday, at: at)
        model.clickEmpty(day: thursday, at: at)
        #expect(model.form == nil)
        model.clickEmpty(day: thursday, at: at)
        #expect(model.form != nil, "and the next click opens again")
    }

    @Test func aClickWhileACardIsOpenOnlyClosesIt() async {
        let (model, _, _) = await make()
        let checkIn = model.events.first { $0.title == "Fernhill rebrand check-in" }!
        model.open(checkIn)
        #expect(model.selected != nil)
        model.clickEmpty(day: thursday, at: nil)
        #expect(model.selected == nil && model.form == nil)
    }

    @Test func aClickOnAMonthDayOpensTheFormForThatDay() async {
        let (model, _, _) = await make()
        model.setSpan(.month)
        let friday = LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: 27))!
        model.clickEmpty(day: friday, at: nil)
        #expect(model.form?.start == model.defaultStart(on: friday))
        #expect(model.focusDay == friday)
    }

    @Test func aClickOnAnEventFocusesItsDay() async {
        let (model, _, _) = await make()
        let shoot = model.events.first { $0.title == "Juniper December shoot" }!
        model.open(shoot)
        #expect(model.focusDay == LocalTime.calendar.startOfDay(for: shoot.start))
    }
}

@MainActor
@Suite(.serialized) struct NeverStale {
    @Test func comingBackToACalendarOlderThanTwoMinutesFetchesAgainAndKeepsDrawing() async {
        final class Clock { var now = snapshotNow }
        let clock = Clock()
        let (model, source, _) = await make(clock: { clock.now })
        let before = source.ranges.count
        model.refreshIfStale()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(source.ranges.count == before, "a minute old is fresh enough")
        clock.now = snapshotNow.addingTimeInterval(3 * 60)
        source.holdWide()
        model.refreshIfStale()
        await waitUntil { source.isHolding }
        #expect(!model.events.isEmpty, "the cached week stays drawn while it is fetched")
        source.letGo()
        await waitUntil { model.status == .idle && source.ranges.count > before }
        #expect(source.ranges.count > before)
    }

    @Test func theNetworkComingBackFetchesAgain() async {
        let (model, source, _) = await make()
        let before = source.ranges.count
        model.networkCameBack()
        await waitUntil { source.ranges.count > before }
        #expect(source.ranges.count > before)
    }

    @Test func aFailedFetchIsTriedOnceMoreAfterThirtySeconds() async {
        let (model, source, _) = await make()
        model.retryDelay = .milliseconds(20)
        source.failFetches("Offline")
        await model.refresh()
        #expect(model.status == .failed("Offline"))
        source.failFetches(nil)
        await waitUntil { model.status == .idle }
        #expect(model.status == .idle, "the one retry brought it back")
    }

    @Test func theRetryHappensOnlyOnce() async {
        let (model, source, _) = await make()
        model.retryDelay = .milliseconds(10)
        source.failFetches("Offline")
        await model.refresh()
        try? await Task.sleep(for: .milliseconds(150))
        source.failFetches(nil)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.status == .failed("Offline"), "after the one retry it waits for a click or the network")
    }

    @Test func aFailedCalendarNeverSaysNothingOn() async {
        let service = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let source = RangeSource()
        let calendar = CalendarModel(source: source, clock: { snapshotNow })
        let model = AppModel(service: service, calendar: calendar, clock: { snapshotNow })
        model.apply(service.current)
        model.oneScreen = true
        await calendar.refresh()
        #expect(model.stripLine != Words.calendarNotLoaded)
        source.failFetches("Offline")
        await calendar.refresh()
        #expect(model.stripLine != Words.calendarNotLoaded, "older events are on show, so the line is the day's own")
        #expect(calendar.isNotLoaded(model.stripDay) && calendar.isStale(model.stripDay), "and the strip adds that it could not refresh")
    }

    @Test func aDayNothingIsLoadedForIsNotLoaded() async {
        let (model, _, _) = await make()
        let far = LocalTime.calendar.date(byAdding: .day, value: 400, to: snapshotNow)!
        #expect(model.isNotLoaded(far))
        #expect(!model.isNotLoaded(snapshotNow))
    }
}

@MainActor
@Suite(.serialized) struct FetchWhatIsAskedFirst {
    @Test func aNarrowRangeIsRequestedBeforeTheWideOne() async {
        let (model, source, _) = await make()
        let before = source.ranges.count
        // Moving to a period that is not loaded starts the fetch by itself.
        model.step(weeks: 30)
        #expect(!model.periodIsLoaded)
        await waitUntil { model.status == .idle && source.ranges.count >= before + 2 }
        let asked = Array(source.ranges.dropFirst(before))
        #expect(asked.count == 2)
        let narrow = asked[0].to.timeIntervalSince(asked[0].from) / 86_400
        let wide = asked[1].to.timeIntervalSince(asked[1].from) / 86_400
        #expect(narrow <= 22, "the period and a week each side")
        #expect(wide >= 98, "then the full window")
        #expect(asked[0].from >= asked[1].from && asked[0].to <= asked[1].to)
    }

    @Test func thePeriodIsDrawnBeforeTheWideFetchLands() async {
        let (model, source, _) = await make()
        source.holdWide()
        model.step(weeks: 30)
        await waitUntil { source.isHolding }
        #expect(model.periodIsLoaded, "the grid has its period while the wide fetch is still out")
        #expect(model.statusLine != .fetching)
        source.letGo()
        await waitUntil { model.status == .idle }
        #expect(model.loadedRange.map { $0.to.timeIntervalSince($0.from) / 86_400 >= 98 } == true)
    }

    @Test func aLoadedPeriodIsRefreshedWithTheWideRangeAlone() async {
        let (model, source, _) = await make()
        let before = source.ranges.count
        await model.refresh()
        #expect(source.ranges.count == before + 1)
    }
}

@MainActor
@Suite(.serialized) struct WritesNeverVanish {
    private func fill(_ model: CalendarModel, into id: String) {
        model.openNew()
        model.form?.title = "Coffee"
        model.form?.calendarID = id
    }

    @Test func addingToAHiddenCalendarTurnsItBackOn() async {
        let (model, _, said) = await make()
        let freelance = model.calendars.first { $0.id == "freelance" }!
        model.toggle(freelance)
        #expect(model.isHidden(freelance))
        fill(model, into: "freelance")
        await model.save()
        #expect(!model.isHidden(freelance))
        #expect(said.texts.contains("Added to Freelance, now shown"))
    }

    @Test func addingToAShownCalendarSaysWhere() async {
        let (model, _, said) = await make()
        fill(model, into: "freelance")
        await model.save()
        #expect(said.texts.contains("Added to Freelance"))
    }

    @Test func theFormMarksHiddenCalendars() async {
        let (model, _, _) = await make()
        let freelance = model.calendars.first { $0.id == "freelance" }!
        model.toggle(freelance)
        #expect(model.isHidden(freelance), "the form's menu reads this to say \"Freelance, hidden\"")
    }

    @Test func anEmptyWeekWithEventsInHiddenCalendarsSaysSoWithShow() async {
        let (model, _, _) = await make()
        for info in model.calendars { model.toggle(info) }
        #expect(model.statusLine == .empty)
        #expect(model.hiddenWithEventsOnShow.count == model.calendars.count - 0 || !model.hiddenWithEventsOnShow.isEmpty)
        #expect(model.hiddenNote?.hasSuffix("hidden.") == true)
        model.showHiddenOnShow()
        #expect(model.statusLine == nil)
        #expect(model.hiddenNote == nil)
    }

    @Test func aFailedWriteWhileMailIsOnShowToastsWithAWayBack() async {
        let (model, source, said) = await make()
        var shown = 0
        model.isShowing = { false }
        model.showCalendar = { shown += 1 }
        source.refuseWrites()
        fill(model, into: "freelance")
        await model.save()
        #expect(said.texts.contains("Couldn't add Coffee: Google said no."))
        #expect(model.writeFailed, "the mode switch's dot is red")
        #expect(model.form?.error == "Google said no.")
        said.buttons["Couldn't add Coffee: Google said no."]?()
        #expect(shown == 1)
        #expect(model.form != nil)
        model.closeForm()
        #expect(!model.writeFailed)
    }

    @Test func aFailedWriteWhileTheCalendarIsOnShowJustReopensTheForm() async {
        let (model, source, said) = await make()
        source.refuseWrites()
        fill(model, into: "freelance")
        await model.save()
        #expect(model.form?.title == "Coffee")
        #expect(!said.texts.contains { $0.hasPrefix("Couldn't add") })
    }

    @Test func savingWithNoConnectionSaysSoInTheForm() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-\(UUID().uuidString).json")
        let seed = SampleCalendarSource(now: snapshotNow)
        let lists = try! await seed.calendars()
        try? CalendarCacheFile(url: file).save(CalendarSnapshot(calendars: lists, events: [], from: snapshotNow, to: snapshotNow.addingTimeInterval(86_400), fetchedAt: snapshotNow))
        let model = CalendarModel(source: nil, sourceMaker: { nil }, cache: CalendarCacheFile(url: file), clock: { snapshotNow })
        model.start()
        await waitUntil { model.status != .idle }
        model.openNew()
        model.form?.title = "Coffee"
        await model.save()
        #expect(model.form?.error == "Not connected to Google Calendar yet. Try again")
        try? FileManager.default.removeItem(at: file)
    }
}

@MainActor
private func makeBoth() async -> AppModel {
    let service = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let model = AppModel(service: service, calendar: calendar, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.apply(service.current)
    model.oneScreen = true
    await calendar.refresh()
    return model
}

private let maren = "\(SampleMailService.freelance.id)/fernhill"
private let jonah = "\(SampleMailService.personal.id)/jonah"
private let nadia = "\(SampleMailService.freelance.id)/nadia"

@MainActor
@Suite(.serialized) struct FromAnEmailToAnEvent {
    @Test func changeFirstOpensTheRealFormFilledInWithTheEmailBeside() async {
        let model = await makeBoth()
        model.open(maren)
        await model.changeBeforeAdding()
        let form = model.calendar.form
        #expect(model.mode == .calendar)
        #expect(model.emailBesideShown && model.openKey == maren, "the email stays beside the week")
        #expect(form?.title == "Fernhill site walk")
        #expect(form.map { LocalTime.dayString($0.start) } == "2026-12-01")
        #expect(form.map { clockTime($0.start) } == "10:30 am")
        #expect(form?.location == "Marrickville centre")
        #expect(form?.notes == model.row(maren)?.thread.subject, "the email's subject goes in the notes")
        #expect(form?.calendarID == "freelance", "the Freelance account goes to the Freelance calendar")
        #expect(model.row(maren)?.event == nil, "nothing is written until Add")
    }

    @Test func theCalendarFollowsTheAccountElseTheLastChoice() async {
        let (model, _, _) = await make()
        #expect(model.home(forAccount: SampleMailService.freelance.email)?.id == "freelance")
        #expect(model.home(forAccount: SampleMailService.personal.email)?.id == SampleCalendarSource.personal.id)
        #expect(model.home(forAccount: "student@northfield.example")?.id == SampleCalendarSource.personal.id, "no calendar for that account: the main one")
        model.openNew()
        model.form?.title = "x"
        model.form?.calendarID = "freelance"
        await model.save()
        #expect(model.home(forAccount: "student@northfield.example")?.id == "freelance", "then the last one used")
    }

    @Test func nWithAnEmailThatStatesAnEventPrefillsFromIt() async {
        let model = await makeBoth()
        model.open(maren)
        model.show(.calendar)
        #expect(model.handle(.n, typing: false))
        #expect(model.calendar.form?.title == "Fernhill site walk")
        #expect(model.emailBesideShown)
    }

    @Test func newEventFromTheMailSidePrefillsToo() async {
        let model = await makeBoth()
        model.open(maren)
        model.newEvent()
        #expect(model.mode == .calendar)
        #expect(model.calendar.form?.title == "Fernhill site walk")
        #expect(model.emailBesideShown)
    }

    @Test func nWithNoStatedEventIsABlankForm() async {
        let model = await makeBoth()
        model.open(jonah)
        model.show(.calendar)
        model.handle(.n, typing: false)
        #expect(model.calendar.form?.title == "")
    }

    @Test func theToastAfterAnAddOffersChangeWhichOpensTheNewEvent() async {
        let model = await makeBoth()
        model.open(maren)
        await model.addToCalendar()
        let toast = model.toasts.last
        #expect(toast?.extra == "Change")
        model.runToastExtra(toast!.id)
        #expect(model.mode == .calendar)
        #expect(model.calendar.form?.editing?.title == "Fernhill site walk", "the form is on the new event")
        #expect(model.emailBesideShown)
    }
}

@MainActor
@Suite(.serialized) struct KeepTheEmailBeside {
    @Test func aClickOnTheStripKeepsTheOpenEmailBesideWhateverItStates() async {
        let model = await makeBoth()
        model.open(jonah)
        #expect(model.openSuggestion == nil)
        model.openCalendar(on: model.stripDay)
        #expect(model.mode == .calendar)
        #expect(model.emailBesideShown && model.openKey == jonah)
    }

    @Test func aClickOnAStripBlockKeepsItToo() async {
        let model = await makeBoth()
        model.open(jonah)
        let event = model.calendar.events.first { $0.title == "Family lunch" }!
        model.openCalendar(showing: event)
        #expect(model.emailBesideShown)
    }

    @Test func theMailKeysActOnTheEmailBesideWhenNoFormIsOpen() async {
        let model = await makeBoth()
        model.open(nadia)
        model.openCalendar(on: model.stripDay)
        #expect(model.emailBesideShown)
        #expect(model.handle(.r, typing: false))
        #expect(model.pane == .draft, "Reply opens in the beside column")
        #expect(model.mode == .calendar && model.emailBesideShown)
    }

    @Test func withAFormOpenTheMailKeysStayOut() async {
        let model = await makeBoth()
        model.open(nadia)
        model.openCalendar(on: model.stripDay)
        model.calendar.openNew()
        #expect(!model.handle(.r, typing: false))
        #expect(model.pane == .none)
    }

    @Test func theKeySheetHasASectionForIt() {
        let titles = KeyHelp.sections(for: .calendar).map(\.title)
        #expect(titles.contains("Email beside the week"))
    }
}
