// Tests the calendar's answers to "which events?" for a repeating event (asked on Save and on Delete, written with that scope, Undo where it can be), Duplicate (⌘D and the event's menu), and quick add from the toolbar's line and the command bar, against the sample calendar with a recording source.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

/// The sample calendar, with every write written down.
private final class Recording: CalendarSource, @unchecked Sendable {
    let sample: SampleCalendarSource
    private let lock = NSLock()
    private var _writes: [String] = []
    var writes: [String] { lock.withLock { _writes } }
    private func note(_ line: String) { lock.withLock { _writes.append(line) } }
    init(_ sample: SampleCalendarSource) { self.sample = sample }

    func calendars() async throws -> [CalendarInfo] { try await sample.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] { try await sample.events(in: calendars, from: from, to: to) }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { note("create \(draft.title)"); return try await sample.create(draft, in: calendar) }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { note("update \(event.title)"); return try await sample.update(event, to: draft) }
    func delete(_ event: CalendarEvent) async throws { note("delete \(event.title)"); try await sample.delete(event) }
    func scopes(for event: CalendarEvent) -> [SeriesScope] { sample.scopes(for: event) }
    func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent {
        note("update \(event.title) \(scope)")
        return try await sample.update(event, to: draft, scope: scope)
    }
    func delete(_ event: CalendarEvent, scope: SeriesScope) async throws { note("delete \(event.title) \(scope)"); try await sample.delete(event, scope: scope) }
}

@MainActor
private func makeModel(deleteGrace: Duration = .zero) async -> (AppModel, Recording) {
    let mail = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let source = Recording(SampleCalendarSource(now: snapshotNow))
    let calendar = CalendarModel(source: source, clock: { snapshotNow })
    calendar.deleteGrace = deleteGrace
    let model = AppModel(service: SpyService(mail), calendar: calendar, clock: { snapshotNow })
    model.openURL = { _ in }
    model.autoDraft = false
    await calendar.refresh()
    model.apply(mail.current)
    model.show(.calendar)
    return (model, source)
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

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    let monday = CalendarModel.monday(of: snapshotNow)
    let date = LocalTime.calendar.date(byAdding: .day, value: day, to: monday)!
    return LocalTime.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!
}

/// Wednesday's Gym, one of nine in the sample's Monday, Wednesday and Friday series over three weeks.
@MainActor
private func wednesdayGym(_ model: AppModel) -> CalendarEvent {
    model.calendar.events.first { $0.title == "Gym" && $0.start == at(2, 7) }!
}

@MainActor
private func gyms(_ model: AppModel) -> [CalendarEvent] { model.calendar.events.filter { $0.title.hasSuffix("Gym") || $0.title == "Morning run" } }

@MainActor
@Suite struct CalendarSeriesTests {
    // MARK: Changing

    @Test func saveOnARepeatingEventAsksFirstAndWritesNothing() async {
        let (model, source) = await makeModel()
        let gym = wednesdayGym(model)
        model.calendar.open(gym)
        model.calendar.form?.title = "Morning run"
        await model.calendar.save()
        #expect(model.calendar.form?.asking == CalendarModel.SeriesQuestion(deleting: false, scopes: [.single, .future, .all]))
        #expect(source.writes.isEmpty, "nothing is written before an answer")
        // Esc goes back to the form, typing kept.
        #expect(model.calendar.escape())
        #expect(model.calendar.form?.asking == nil && model.calendar.form?.title == "Morning run")
    }

    @Test func onlyThisEventChangesOneAndKeepsUndo() async {
        let (model, source) = await makeModel()
        var toasts: [(String, String?)] = []
        model.calendar.toast = { text, action, _, _ in toasts.append((text, action)) }
        model.calendar.open(wednesdayGym(model))
        model.calendar.form?.title = "Morning run"
        await model.calendar.save()
        await model.calendar.answer(.single)
        #expect(source.writes == ["update Gym"])
        #expect(gyms(model).filter { $0.title == "Morning run" }.count == 1)
        #expect(toasts.last?.0 == "Event changed" && toasts.last?.1 == "Undo")
    }

    @Test func commandReturnWhileAskingIsOnlyThisEvent() async {
        let (model, source) = await makeModel()
        model.calendar.open(wednesdayGym(model))
        model.calendar.form?.notes = "Legs"
        await model.calendar.save()
        #expect(model.calendar.form?.asking != nil)
        await model.calendar.save()
        #expect(source.writes == ["update Gym"])
    }

    @Test func allEventsChangesEveryLoadedOneAndSaysThereIsNoUndo() async {
        let (model, source) = await makeModel()
        var toasts: [(String, String?)] = []
        model.calendar.toast = { text, action, _, _ in toasts.append((text, action)) }
        model.calendar.open(wednesdayGym(model))
        model.calendar.form?.title = "Morning run"
        await model.calendar.save()
        #expect(model.calendar.form?.asking?.note == "A change to more than this one can't be undone.")
        await model.calendar.answer(.all)
        #expect(source.writes == ["update Gym all"])
        #expect(model.calendar.form == nil)
        #expect(model.calendar.events.filter { $0.title == "Gym" }.isEmpty)
        #expect(model.calendar.events.filter { $0.title == "Morning run" }.count == 9)
        #expect(toasts.last?.0 == "Changed every repeat" && toasts.last?.1 == nil)
    }

    @Test func thisAndFollowingLeavesEarlierOnesAlone() async {
        let (model, source) = await makeModel()
        model.calendar.open(wednesdayGym(model))
        model.calendar.form?.title = "Morning run"
        await model.calendar.save()
        await model.calendar.answer(.future)
        #expect(source.writes == ["update Gym future"])
        let runs = model.calendar.events.filter { $0.title == "Morning run" }
        #expect(runs.count == 5 && runs.allSatisfy { $0.start >= at(2, 7) })
        #expect(model.calendar.events.filter { $0.title == "Gym" }.count == 4)
    }

    @Test func aFailedSeriesChangePutsThemBackAndReopensTheForm() async {
        struct Refusing: CalendarSource {
            let sample: SampleCalendarSource
            func calendars() async throws -> [CalendarInfo] { try await sample.calendars() }
            func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] { try await sample.events(in: calendars, from: from, to: to) }
            func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { throw MailError("no") }
            func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { throw MailError("no") }
            func delete(_ event: CalendarEvent) async throws { throw MailError("no") }
            func scopes(for event: CalendarEvent) -> [SeriesScope] { SeriesScope.allCases }
            func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent { throw MailError("Google said no.") }
            func delete(_ event: CalendarEvent, scope: SeriesScope) async throws { throw MailError("no") }
        }
        let calendar = CalendarModel(source: Refusing(sample: SampleCalendarSource(now: snapshotNow)), clock: { snapshotNow })
        await calendar.refresh()
        let gym = calendar.events.first { $0.title == "Gym" && $0.start == at(2, 7) }!
        calendar.open(gym)
        calendar.form?.title = "Morning run"
        await calendar.save()
        await calendar.answer(.all)
        #expect(calendar.events.filter { $0.title == "Gym" }.count == 9)
        #expect(calendar.form?.error == "Google said no." && calendar.form?.title == "Morning run" && calendar.form?.asking == nil)
    }

    @Test func aPlainEventIsNeverAsked() async {
        let (model, source) = await makeModel()
        let shoot = model.calendar.events.first { $0.title == "Juniper December shoot" }!
        model.calendar.open(shoot)
        model.calendar.form?.title = "Juniper shoot"
        await model.calendar.save()
        #expect(model.calendar.form == nil)
        #expect(source.writes == ["update Juniper December shoot"])
    }

    @Test func anOccurrenceWhoseSeriesIsUnknownIsChangedAloneAsBefore() async {
        let (model, source) = await makeModel()
        // The lecture's sample calendar is view only; a repeating event with no series stands in for an old cache.
        var gym = wednesdayGym(model)
        gym.seriesID = nil
        #expect(model.calendar.seriesQuestion(for: gym, deleting: false) == nil)
        #expect(source.writes.isEmpty)
    }

    // MARK: Deleting

    @Test func deleteKeyOnARepeatingEventAsksInItsForm() async {
        let (model, source) = await makeModel()
        let gym = wednesdayGym(model)
        model.calendar.selected = gym
        #expect(model.handle(.delete, typing: false))
        #expect(model.calendar.form?.editing?.id == gym.id)
        #expect(model.calendar.form?.asking == CalendarModel.SeriesQuestion(deleting: true, scopes: [.single, .future, .all]))
        #expect(source.writes.isEmpty)
        // Save does nothing while it asks which events to delete.
        await model.calendar.save()
        #expect(source.writes.isEmpty)
        #expect(model.calendar.events.contains { $0.id == gym.id })
    }

    @Test func deleteThisAndFollowingWithUndo() async {
        let (model, source) = await makeModel(deleteGrace: .seconds(30))
        var undo: (() -> Void)?
        var toasts: [String] = []
        model.calendar.toast = { text, _, _, run in toasts.append(text); if let run { undo = run } }
        let gym = wednesdayGym(model)
        model.calendar.requestDelete(gym)
        await model.calendar.answer(.future)
        #expect(model.calendar.form == nil)
        #expect(toasts.last == "Deleted Gym and the ones after it")
        let left = model.calendar.events.filter { $0.title == "Gym" }
        #expect(left.count == 4 && left.allSatisfy { $0.start < gym.start })
        // A fetch in the Undo time never draws them back.
        await model.calendar.refresh()
        #expect(model.calendar.events.filter { $0.title == "Gym" }.count == 4)
        undo?()
        #expect(model.calendar.events.filter { $0.title == "Gym" }.count == 9)
        #expect(source.writes.isEmpty, "Undo in time: Google is never told")
    }

    @Test func deleteAllEventsReachesGoogleWithItsScope() async {
        let (model, source) = await makeModel()
        model.calendar.requestDelete(wednesdayGym(model))
        await model.calendar.answer(.all)
        #expect(await waitFor { source.writes == ["delete Gym all"] })
        #expect(await waitFor { !model.calendar.events.contains { $0.title == "Gym" } })
    }

    @Test func aDeleteStillWaitingIsSentWithItsScopeOnQuit() async {
        let (model, source) = await makeModel(deleteGrace: .seconds(30))
        model.calendar.requestDelete(wednesdayGym(model))
        await model.calendar.answer(.single)
        #expect(source.writes.isEmpty)
        await model.calendar.flushPending()
        #expect(source.writes == ["delete Gym single"])
        #expect(model.calendar.events.filter { $0.title == "Gym" }.count == 8)
    }

    @Test func aPlainEventIsDeletedAtOnceAsBefore() async {
        let (model, source) = await makeModel()
        let shoot = model.calendar.events.first { $0.title == "Juniper December shoot" }!
        model.calendar.requestDelete(shoot)
        #expect(model.calendar.form == nil)
        #expect(await waitFor { source.writes == ["delete Juniper December shoot single"] })
    }

    // MARK: Duplicate

    @Test func commandDCopiesTheOpenEventIntoANewForm() async {
        let (model, source) = await makeModel()
        let shoot = model.calendar.events.first { $0.title == "Juniper December shoot" }!
        model.calendar.open(shoot)
        #expect(model.handle(.commandD, typing: false))
        let form = model.calendar.form
        #expect(form?.editing == nil)
        #expect(form?.title == shoot.title && form?.start == shoot.start && form?.end == shoot.end)
        #expect(form?.location == shoot.location && form?.calendarID == shoot.calendarID && form?.isDirty == true)
        #expect(source.writes.isEmpty, "nothing is written until Add")
        await model.calendar.save()
        #expect(await waitFor { source.writes == ["create Juniper December shoot"] })
        #expect(model.calendar.events.filter { $0.title == shoot.title }.count == 2)
    }

    @Test func duplicateOfAViewOnlyEventGoesInACalendarThatCanBeWritten() async {
        let (model, _) = await makeModel()
        let lecture = model.calendar.events.first { $0.title == "Economics lecture" }!
        model.calendar.duplicate(lecture)
        #expect(model.calendar.form?.title == "Economics lecture")
        #expect(model.calendar.form?.calendarID != lecture.calendarID)
        #expect(model.calendar.form?.repeatRule == nil, "the repeat is never copied")
    }

    @Test func duplicateOfAnAllDayEventKeepsItsDays() async {
        let (model, _) = await makeModel()
        let invoice = model.calendar.events.first { $0.title == "Fernhill invoice due" }!
        model.calendar.duplicate(invoice)
        #expect(model.calendar.form?.isAllDay == true && model.calendar.form?.start == invoice.start && model.calendar.form?.end == invoice.start)
    }

    @Test func commandDWithNothingOpenDoesNothing() async {
        let (model, _) = await makeModel()
        #expect(!model.handle(.commandD, typing: false))
        #expect(model.calendar.form == nil)
    }

    // MARK: Quick add

    @Test func quickAddOpensAFilledFormAndWritesNothing() async {
        let (model, source) = await makeModel()
        #expect(model.quickAdd("standup weekdays 9am"))
        let form = model.calendar.form
        #expect(form?.title == "standup" && form?.repeatRule == .weekdays && form?.isDirty == true)
        // Thursday 26 November at 2:10 pm: 9 am has gone, so it starts on Friday.
        #expect(form?.start == at(4, 9) && form?.end == at(4, 10))
        #expect(source.writes.isEmpty)
        await model.calendar.save()
        #expect(await waitFor { source.writes == ["create standup"] })
    }

    @Test func quickAddNeverReplacesAFormWithTyping() async {
        let (model, _) = await makeModel()
        model.calendar.openNew()
        model.calendar.form?.title = "Half typed"
        #expect(!model.quickAdd("lunch fri 1pm"))
        #expect(model.calendar.form?.title == "Half typed")
    }

    @Test func theCommandBarOffersANewEventWhenTheWordsSayWhen() async {
        let (model, source) = await makeModel()
        model.openCommandBar()
        model.commandQuery = "lunch with Sam fri 1pm"
        let item = model.commandItems.first { $0.id == "quick-add" }
        #expect(item?.label == "New event: lunch with Sam")
        #expect(item?.hint == "Fri 27 Nov, 1 to 2 pm")
        await model.run(item!)
        #expect(model.calendar.form?.title == "lunch with Sam" && model.calendar.form?.start == at(4, 13))
        #expect(source.writes.isEmpty)
        // Words with no when in them are only a search.
        model.openCommandBar()
        model.commandQuery = "lunch"
        #expect(!model.commandItems.contains { $0.id == "quick-add" })
    }

    @Test func theCommandBarOffersItFromTheMailSideToo() async {
        let (model, _) = await makeModel()
        model.show(.mail)
        model.openCommandBar()
        model.commandQuery = "dentist tomorrow 3:30-4:15"
        let item = model.commandItems.first { $0.id == "quick-add" }
        #expect(item?.label == "New event: dentist")
        if case .searchAll = model.commandItems.last?.action {} else { Issue.record("Search all mail stays last") }
        await model.run(item!)
        #expect(model.mode == .calendar)
        #expect(model.calendar.form?.start == at(4, 15, 30) && model.calendar.form?.end == at(4, 16, 15))
    }
}
