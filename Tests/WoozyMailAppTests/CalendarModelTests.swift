// Tests the calendar's state against the sample source: the week on show, overlapping events side by side, what mail is told about a clash, and create, change and delete with Undo.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

@MainActor
private func makeCalendar() async -> (CalendarModel, SampleCalendarSource) {
    let source = SampleCalendarSource(now: snapshotNow)
    let model = CalendarModel(source: source, clock: { snapshotNow })
    model.deleteGrace = .zero
    await model.refresh()
    return (model, source)
}

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    let monday = CalendarModel.monday(of: snapshotNow)
    let date = LocalTime.calendar.date(byAdding: .day, value: day, to: monday)!
    return LocalTime.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!
}

private func event(_ title: String, _ start: Date, _ end: Date, calendar: String = "a") -> CalendarEvent {
    CalendarEvent(id: "\(calendar)/\(title)", eventID: title, calendarID: calendar, accountEmail: "e@example.com", title: title, start: start, end: end,
                  isAllDay: false, location: nil, notes: nil, webURL: nil, isRecurring: false, originalStart: nil, isFree: false, guestCount: 0, myResponse: nil)
}

@MainActor
@Suite struct CalendarModelTests {
    @Test func theWeekStartsOnMondayAndIsNamedInWords() async {
        let (model, _) = await makeCalendar()
        // The sample day is Thursday 26 November 2026.
        #expect(LocalTime.dayString(model.weekStart) == "2026-11-23")
        #expect(model.days.count == 7)
        #expect(model.weekTitle == "23 – 29 November 2026")
        #expect(model.monthTitle == "November 2026")
        model.step(weeks: 1)
        #expect(model.weekTitle == "30 Nov – 6 Dec 2026")
        #expect(model.monthTitle == "December 2026")
        #expect(!model.showsThisWeek)
        model.showToday()
        #expect(model.showsThisWeek)
        #expect(model.monthGrid.count == 42)
        #expect(LocalTime.dayString(model.monthGrid[0]) == "2026-10-26", "the grid starts on the Monday on or before the 1st")
    }

    @Test func overlappingEventsSitSideBySideAndSeparateOnesTakeTheFullWidth() {
        let day = at(0, 0)
        let placed = CalendarModel.place([
            event("a", at(0, 9), at(0, 11)),
            event("b", at(0, 10), at(0, 12)),
            event("c", at(0, 11), at(0, 12)),
            event("d", at(0, 14), at(0, 15)),
        ], from: day, to: day.addingTimeInterval(86_400))
        func find(_ title: String) -> CalendarModel.Placed { placed.first { $0.event.title == title }! }
        #expect(find("a").column == 0)
        #expect(find("b").column == 1)
        #expect(find("c").column == 0, "c starts when a ends, so it takes a's column")
        #expect(find("a").columns == 2 && find("b").columns == 2 && find("c").columns == 2)
        #expect(find("d").columns == 1, "an event on its own takes the full width")
    }

    @Test func eventsThatStartWellApartCascadeInsteadOfSqueezing() {
        // A 113 pt week column, two overlapping events: the first keeps the whole column, the later one lies over it 16 in.
        let first = Lanes.frame(column: 0, of: 2, in: 113, cascade: true)
        let later = Lanes.frame(column: 1, of: 2, in: 113, cascade: true)
        #expect(first.x == 2 && first.width == 107)
        #expect(later.x == 18 && later.width == 91)
        // Without a cascade they keep the 56 minimum, spread over the room.
        #expect(Lanes.frame(column: 0, of: 2, in: 113).width == 56)
        // Wide enough for an even share, a cascade changes nothing.
        #expect(Lanes.frame(column: 1, of: 2, in: 300, cascade: true) == Lanes.frame(column: 1, of: 2, in: 300))

        let day = at(0, 0)
        let placed = CalendarModel.place([
            event("studio", at(0, 13), at(0, 16)),
            event("hold", at(0, 15), at(0, 16)),
            event("call", at(0, 9), at(0, 10)),
            event("talk", at(0, 9, 15), at(0, 10)),
        ], from: day, to: day.addingTimeInterval(86_400))
        func find(_ title: String) -> CalendarModel.Placed { placed.first { $0.event.title == title }! }
        #expect(Lanes.cascades(find("studio"), among: placed) && Lanes.cascades(find("hold"), among: placed), "two hours apart: they cascade")
        #expect(!Lanes.cascades(find("call"), among: placed) && !Lanes.cascades(find("talk"), among: placed), "15 minutes apart: side by side")
        let hold = Lanes.slot(find("hold"), among: placed, in: 113)
        #expect(hold.liesOver && hold.x == 18 && hold.width == 91)
        #expect(!Lanes.slot(find("studio"), among: placed, in: 113).liesOver)
    }

    @Test func aCascadeStacksByStartSoAReusedColumnIsNeverBuried() {
        // c takes a's freed column 0, but starts after b: it must lie over b, one step further in, not under it.
        let day = at(0, 0)
        let placed = CalendarModel.place([
            event("a", at(0, 9), at(0, 10)),
            event("b", at(0, 9, 45), at(0, 12)),
            event("c", at(0, 10, 30), at(0, 11)),
        ], from: day, to: day.addingTimeInterval(86_400))
        func slot(_ title: String) -> Lanes.Slot { Lanes.slot(placed.first { $0.event.title == title }!, among: placed, in: 113) }
        #expect(placed.first { $0.event.title == "c" }!.column == 0, "c reuses a's column")
        let a = slot("a"), b = slot("b"), c = slot("c")
        #expect(a.x == 2 && b.x == 18 && c.x == 34, "each later start one step further in")
        #expect(c.layer > b.layer && b.layer > a.layer, "the later start lies on top")
        #expect(c.liesOver && b.liesOver && !a.liesOver)
        #expect(c.width >= Lanes.minimum)
    }

    @Test func aRunWithTwoCloseStartsStaysSideBySideThroughout() {
        // a and b start 10 minutes apart, so the run keeps its columns; c, two hours later, must not lie over a squeezed a.
        let day = at(0, 0)
        let placed = CalendarModel.place([
            event("a", at(0, 13), at(0, 16)),
            event("b", at(0, 13, 10), at(0, 14)),
            event("c", at(0, 15), at(0, 16)),
        ], from: day, to: day.addingTimeInterval(86_400))
        func find(_ title: String) -> CalendarModel.Placed { placed.first { $0.event.title == title }! }
        #expect(!Lanes.cascades(find("c"), among: placed), "the run does not cascade")
        let a = Lanes.slot(find("a"), among: placed, in: 113), c = Lanes.slot(find("c"), among: placed, in: 113)
        #expect(!c.liesOver && c.width == 56 && a.width == 56)
        let b = Lanes.slot(find("b"), among: placed, in: 113)
        #expect(c.x == b.x && c.x > a.x + a.width / 2, "c sits in b's column beside a, not over a's words")
    }

    @Test func hidingACalendarHidesItsEvents() async {
        let (model, _) = await makeCalendar()
        let before = model.timed(on: at(0, 0)).count
        #expect(before == 2, "Monday has the gym and the lecture")
        model.toggle(SampleCalendarSource.uni)
        #expect(model.timed(on: at(0, 0)).map(\.event.title) == ["Gym"])
        model.toggle(SampleCalendarSource.uni)
        #expect(model.timed(on: at(0, 0)).count == before)
    }

    @Test func mailIsToldWhatAnEventClashesWith() async {
        let (model, _) = await makeCalendar()
        let clash = BriefEvent(title: "Call", date: "2026-11-23", time: "11:00", quote: "Monday at 11am")
        #expect(model.availability(for: clash) == "Clashes with Economics lecture, 10:00 am to 12:00 pm.")
        let free = BriefEvent(title: "Site walk", date: "2026-12-01", time: "10:30", quote: "Tuesday 1 Dec at 10:30am")
        #expect(model.availability(for: free) == "You're free then.")
        #expect(model.availability(for: BriefEvent(title: "Due", date: "2026-11-27", quote: "by Friday")) == nil, "an all-day entry clashes with nothing")
        #expect(model.availability(for: BriefEvent(title: "Far", date: "2027-06-01", time: "10:00", quote: "1 June")) == nil, "a day that is not loaded says nothing")
    }

    @Test func whatIsStillToComeToday() async {
        let (model, _) = await makeCalendar()
        // 2:10 pm on Thursday: the 1 pm block is still running and the 4 pm playtest is to come.
        #expect(model.comingToday().map(\.title) == ["Draft Juniper posts", "Tidepool playtest with Kofi and Marek"])
    }

    @Test func aNewEventIsWrittenShownAndCanBeUndone() async {
        let (model, source) = await makeCalendar()
        var toasts: [(String, String?)] = []
        var undo: (() -> Void)?
        model.toast = { text, action, _, run in toasts.append((text, action)); undo = run }
        model.openNew(at: at(4, 9))
        #expect(model.form?.calendarID == SampleCalendarSource.personal.id, "a new event goes on the main calendar unless another is picked")
        await model.save()
        #expect(model.form?.error == "Give the event a title first.")
        model.form?.title = "Dentist"
        await model.save()
        #expect(model.form == nil)
        #expect(model.selected == nil, "a new event is drawn, not opened: no card comes up on it")
        #expect(model.timed(on: at(4, 0)).contains { $0.event.title == "Dentist" })
        #expect(toasts.last?.1 == "Undo")
        undo?()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!model.events.contains { $0.title == "Dentist" })
        let after = try? await source.events(in: [SampleCalendarSource.personal], from: at(0, 0), to: at(7, 0))
        #expect(after?.contains { $0.title == "Dentist" } == false, "Undo removed it from the calendar itself")
    }

    @Test func anEndBeforeTheStartIsRefused() async {
        let (model, _) = await makeCalendar()
        model.openNew(at: at(4, 9))
        model.form?.title = "Backwards"
        model.form?.end = at(4, 8)
        await model.save()
        #expect(model.form?.error == "The end has to be after the start.")
    }

    @Test func eventsWithGuestsAndViewOnlyCalendarsCannotBeChangedHere() async {
        let (model, _) = await makeCalendar()
        let checkIn = model.events.first { $0.title == "Fernhill rebrand check-in" }!
        #expect(!model.canChange(checkIn), "it has guests, who could be emailed about a change")
        let lecture = model.events.first { $0.title == "Economics lecture" }!
        #expect(!model.canChange(lecture), "the Northfield calendar is view only")
        model.delete(checkIn)
        #expect(model.events.contains { $0.id == checkIn.id })
        model.openEdit(lecture)
        #expect(model.form == nil)
    }

    @Test func deleteWaitsForUndoAndUndoBringsTheEventBack() async {
        let (model, source) = await makeCalendar()
        model.deleteGrace = .seconds(5)
        var undo: (() -> Void)?
        model.toast = { _, _, _, run in undo = run }
        let cookout = model.events.first { $0.title == "Cookout" }!
        model.delete(cookout)
        #expect(!model.events.contains { $0.id == cookout.id }, "it leaves the grid at once")
        let still = try? await source.events(in: [SampleCalendarSource.personal], from: at(0, 0), to: at(7, 0))
        #expect(still?.contains { $0.id == cookout.id } == true, "nothing reaches the calendar during the Undo time")
        undo?()
        #expect(model.events.contains { $0.id == cookout.id })
    }

    @Test func changingAnEventKeepsItsPlaceInTheGrid() async {
        let (model, _) = await makeCalendar()
        let dinner = model.events.first { $0.title == "Dinner at Jonah's" }!
        model.openEdit(dinner)
        model.form?.title = "Dinner at Jonah's place"
        await model.save()
        #expect(model.events.filter { $0.id == dinner.id }.map(\.title) == ["Dinner at Jonah's place"])
    }

    @Test func aNewEventsRoomIsKeptWhileItsFormIsOpenSoAddMovesNothingBesideIt() async {
        let (model, _) = await makeCalendar()
        let thursday = at(3, 0)
        func draftPosts(_ placed: [CalendarModel.Placed]) -> CalendarModel.Placed? { placed.first { $0.event.title == "Draft Juniper posts" } }
        #expect(draftPosts(model.laidOut(on: thursday))?.columns == 1)
        model.openNew(at: at(3, 14, 30), until: at(3, 15, 30))
        let open = model.laidOut(on: thursday)
        let kept = open.first { $0.id == CalendarModel.formSlotID }
        #expect(draftPosts(open)?.columns == 2, "the event it overlaps makes room as soon as the form opens")
        #expect(kept?.column == 1)
        #expect(!model.events.contains { $0.id == CalendarModel.formSlotID }, "the kept room is never an event")
        let slot = model.formSlot
        model.form?.title = "Fernhill call"
        #expect(model.formSlot == slot, "typing the title does not touch the layout")
        await model.save()
        let added = model.laidOut(on: thursday)
        #expect(draftPosts(added)?.columns == 2 && draftPosts(added)?.column == draftPosts(open)?.column)
        #expect(added.first { $0.event.title == "Fernhill call" }?.column == kept?.column)
        #expect(model.formSlot == nil)
    }

    @Test func allDayEventsKeepOneRowAcrossTheirDays() async {
        let (model, _) = await makeCalendar()
        let thursday = at(3, 0), friday = at(4, 0)
        model.openNew(at: at(3, 9))
        model.setFormAllDay(true)
        model.setFormEnd(at(5, 0))
        // Friday already has an all-day event; the new one started first, so it takes the top row there as on Thursday.
        #expect(model.allDayFormRow(on: thursday) == 0)
        #expect(model.allDayFormRow(on: friday) == 0)
        #expect(model.allDayFormRow(on: at(6, 0)) == nil)
        model.form?.title = "Fernhill offsite"
        await model.save()
        #expect(model.allDay(on: friday).first?.title == "Fernhill offsite")
    }
}

@MainActor
@Suite struct MailAndCalendarTogether {
    private func makeBoth() async -> (AppModel, SampleMailService) {
        let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
        let model = AppModel(service: sample, calendar: calendar, clock: { snapshotNow })
        model.autoDraft = false
        model.apply(sample.current)
        await calendar.refresh()
        return (model, sample)
    }

    @Test func anEventAddedFromAnEmailShowsInTheCalendarAndLeadsBackToTheEmail() async {
        let (model, sample) = await makeBoth()
        let maren = "\(SampleMailService.freelance.id)/fernhill"
        #expect(model.calendarSuggestions.map(\.event.title) == ["Fernhill site walk"], "the calendar lists what mail knows and it lacks")
        await model.addToCalendar(maren)
        model.apply(sample.current)
        #expect(model.calendarSuggestions.isEmpty)
        let made = model.calendar.events.first { $0.title == "Fernhill site walk" }
        #expect(made != nil, "it is in the calendar at once")
        #expect(made.flatMap { model.emailKey(for: $0) } == maren)
        model.showInCalendar(model.row(maren)!.event!)
        #expect(model.mode == .calendar)
        #expect(model.calendar.weekTitle == "30 Nov – 6 Dec 2026")
        #expect(model.calendar.form?.editing?.title == "Fernhill site walk", "open as its form, with the way back to the email in it")
        model.showEmail(maren)
        #expect(model.mode == .mail)
        #expect(model.openKey == maren)
    }

    @Test func calendarKeysMoveWeeksAndNeverTouchMail() async {
        let (model, _) = await makeBoth()
        model.show(.calendar)
        #expect(model.handle(.j, typing: false))
        #expect(model.calendar.weekTitle == "30 Nov – 6 Dec 2026")
        #expect(model.handle(.t, typing: false))
        #expect(model.calendar.showsThisWeek)
        #expect(!model.handle(.e, typing: false), "E archives nothing while the calendar is on show")
        #expect(model.screen == .inbox)
        model.calendar.openNew()
        #expect(!model.handle(.j, typing: true), "letters typed into the form are left alone")
        #expect(model.handle(.escape, typing: true))
        #expect(model.calendar.form == nil)
    }
}

// MARK: - Periods, keys, drags, the card, the clock and the form

private func sydney(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    LocalTime.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func hour(_ date: Date) -> Int { LocalTime.calendar.component(.hour, from: date) }

/// Fetches give back what the source held before any change, as a fetch that started before a write would.
private final class StaleSource: CalendarSource, @unchecked Sendable {
    let sample: SampleCalendarSource
    let frozen: [CalendarEvent]
    init(now: Date) async {
        sample = SampleCalendarSource(now: now)
        frozen = (try? await sample.events(in: try await sample.calendars(), from: .distantPast, to: .distantFuture)) ?? []
    }
    func calendars() async throws -> [CalendarInfo] { try await sample.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] { frozen }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { try await sample.create(draft, in: calendar) }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { try await sample.update(event, to: draft) }
    func delete(_ event: CalendarEvent) async throws { try await sample.delete(event) }
}

/// Reads like the sample, refuses every change.
private final class RefusingSource: CalendarSource, @unchecked Sendable {
    struct Refused: LocalizedError { var errorDescription: String? { "Google said no" } }
    let sample = SampleCalendarSource(now: snapshotNow)
    func calendars() async throws -> [CalendarInfo] { try await sample.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] { try await sample.events(in: calendars, from: from, to: to) }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { throw Refused() }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { throw Refused() }
    func delete(_ event: CalendarEvent) async throws { throw Refused() }
}

/// Answers a fetch only after a while, so the model can be seen fetching.
private final class SlowSource: CalendarSource, @unchecked Sendable {
    let sample = SampleCalendarSource(now: snapshotNow)
    func calendars() async throws -> [CalendarInfo] { try await sample.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        try await Task.sleep(for: .milliseconds(400))
        return try await sample.events(in: calendars, from: from, to: to)
    }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { try await sample.create(draft, in: calendar) }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { try await sample.update(event, to: draft) }
    func delete(_ event: CalendarEvent) async throws { try await sample.delete(event) }
}

@Suite struct CalendarPeriodTests {
    @Test func everySpanAcrossAMonthEnd() {
        let monday = sydney(2026, 11, 30, 14)
        let day = CalendarPeriod.start(of: .day, containing: monday)
        #expect(LocalTime.dayString(day) == "2026-11-30" && hour(day) == 0)
        #expect(LocalTime.dayString(CalendarPeriod.step(day, span: .day, by: 1)) == "2026-12-01")
        #expect(CalendarPeriod.days(start: day, span: .day).count == 1)
        #expect(CalendarPeriod.title(start: day, span: .day, now: monday) == "Monday 30 November 2026")

        let three = CalendarPeriod.start(of: .threeDays, containing: monday)
        #expect(CalendarPeriod.days(start: three, span: .threeDays).map(LocalTime.dayString) == ["2026-11-30", "2026-12-01", "2026-12-02"])
        #expect(LocalTime.dayString(CalendarPeriod.step(three, span: .threeDays, by: 1)) == "2026-12-03")
        #expect(CalendarPeriod.title(start: three, span: .threeDays, now: monday) == "30 Nov – 2 Dec 2026")

        let week = CalendarPeriod.start(of: .week, containing: sydney(2026, 12, 3, 9))
        #expect(LocalTime.dayString(week) == "2026-11-30")
        #expect(CalendarPeriod.days(start: week, span: .week).count == 7)
        #expect(CalendarPeriod.title(start: week, span: .week, now: monday) == "30 Nov – 6 Dec 2026")
        #expect(LocalTime.dayString(CalendarPeriod.step(week, span: .week, by: -1)) == "2026-11-23")

        let month = CalendarPeriod.start(of: .month, containing: monday)
        #expect(LocalTime.dayString(month) == "2026-11-01")
        let grid = CalendarPeriod.days(start: month, span: .month)
        #expect(grid.count == 42 && LocalTime.dayString(grid[0]) == "2026-10-26" && LocalTime.dayString(grid[41]) == "2026-12-06")
        #expect(CalendarPeriod.title(start: month, span: .month, now: monday) == "November 2026")
        let december = CalendarPeriod.step(month, span: .month, by: 1)
        #expect(LocalTime.dayString(december) == "2026-12-01")
        #expect(CalendarPeriod.title(start: CalendarPeriod.step(december, span: .month, by: 1), span: .month, now: monday) == "January 2027")
        #expect(CalendarPeriod.contains(sydney(2026, 11, 30, 23), start: month, span: .month))
        #expect(!CalendarPeriod.contains(sydney(2026, 12, 1), start: month, span: .month), "the grid's spill-over days are not the month")
        #expect(CalendarPeriod.title(start: three, span: .threeDays, now: monday, short: true) == "30 Nov – 2 Dec")
        #expect(CalendarPeriod.title(start: day, span: .day, now: monday, short: true) == "Mon 30 Nov")
        let nextYear = CalendarPeriod.step(day, span: .day, by: 40)
        #expect(CalendarPeriod.title(start: nextYear, span: .day, now: monday, short: true) == "Sat 9 Jan 2027", "another year's day says its year")
        #expect(CalendarPeriod.title(start: month, span: .month, now: monday, short: true) == "Nov 2026")
    }

    @Test func daylightSavingNeverShiftsADay() {
        // Sydney's clocks went back on Sunday 5 April 2026 and forward on Sunday 4 October 2026.
        for sunday in [sydney(2026, 4, 5, 12), sydney(2026, 10, 4, 12)] {
            let week = CalendarPeriod.start(of: .week, containing: sunday)
            let days = CalendarPeriod.days(start: week, span: .week)
            #expect(days.allSatisfy { hour($0) == 0 }, "every day starts at midnight")
            #expect(LocalTime.dayString(days[6]) == LocalTime.dayString(sunday))
            let next = CalendarPeriod.step(week, span: .week, by: 1)
            #expect(hour(next) == 0 && LocalTime.calendar.component(.weekday, from: next) == 2)
            let day = CalendarPeriod.start(of: .day, containing: sunday)
            #expect(hour(CalendarPeriod.step(day, span: .day, by: 1)) == 0)
            let three = CalendarPeriod.days(start: CalendarPeriod.start(of: .threeDays, containing: sunday.addingTimeInterval(-86_400)), span: .threeDays)
            #expect(three.allSatisfy { hour($0) == 0 } && three.count == 3)
            let month = CalendarPeriod.days(start: CalendarPeriod.start(of: .month, containing: sunday), span: .month)
            #expect(month.allSatisfy { hour($0) == 0 })
        }
        let sunday = sydney(2026, 10, 4)
        #expect(CalendarModel.wallHours(of: sydney(2026, 10, 4, 15), on: sunday) == 15, "3 pm sits on the 3 pm row on the day the clocks change")
    }

    @Test func swipesStepOncePerGesture() {
        var swipe = SwipeAccumulator()
        #expect(swipe.feed(dx: -30, dy: 2, phase: .began, momentum: false, time: 0) == nil)
        #expect(swipe.feed(dx: -40, dy: 1, phase: .changed, momentum: false, time: 0.02) == 1, "content pushed left goes forward in time")
        #expect(swipe.feed(dx: -80, dy: 0, phase: .changed, momentum: false, time: 0.04) == nil, "one step per gesture")
        #expect(swipe.feed(dx: 0, dy: 0, phase: .ended, momentum: false, time: 0.05) == nil)
        #expect(swipe.feed(dx: -200, dy: 0, phase: .changed, momentum: true, time: 0.06) == nil, "momentum never steps")
        #expect(swipe.feed(dx: 70, dy: 0, phase: .began, momentum: false, time: 1) == 1 * -1, "a new gesture steps again, back this time")
        var vertical = SwipeAccumulator()
        #expect(vertical.feed(dx: 50, dy: 60, phase: .began, momentum: false, time: 0) == nil)
        #expect(vertical.feed(dx: 50, dy: 60, phase: .changed, momentum: false, time: 0.1) == nil, "mostly vertical never steps")
        #expect(!SwipeAccumulator.isHorizontal(dx: 2, dy: 10), "a mostly vertical scroll passes through to the hours")
        #expect(SwipeAccumulator.isHorizontal(dx: -12, dy: 2))
        var wheel = SwipeAccumulator()
        #expect(wheel.feed(dx: -1, dy: 0, phase: .none, momentum: false, time: 0, precise: false) == 1)
        #expect(wheel.feed(dx: -1, dy: 0, phase: .none, momentum: false, time: 0.2, precise: false) == nil, "the same flick")
        #expect(wheel.feed(dx: 1, dy: 0, phase: .none, momentum: false, time: 0.6, precise: false) == -1, "a pause starts a new one")
        #expect(SwipeAccumulator.topLeft(CGPoint(x: 10, y: 700), contentHeight: 800) == CGPoint(x: 10, y: 100))
    }

    @Test func theCardSitsBesideItsEvent() {
        let container = CGRect(x: 0, y: 58, width: 900, height: 700)
        let card = CGSize(width: 320, height: 220)
        let monday = CGRect(x: 60, y: 300, width: 110, height: 60)
        #expect(CardPlacement.place(event: monday, container: container, card: card) == CGPoint(x: 178, y: 300), "room at the right")
        let sunday = CGRect(x: 780, y: 300, width: 110, height: 60)
        #expect(CardPlacement.place(event: sunday, container: container, card: card) == CGPoint(x: 452, y: 300), "no room at the right, so left")
        let low = CGRect(x: 60, y: 700, width: 110, height: 40)
        #expect(CardPlacement.place(event: low, container: container, card: card).y == 526, "kept 12 points above the bottom")
        let above = CGRect(x: 60, y: -400, width: 110, height: 40)
        #expect(CardPlacement.place(event: above, container: container, card: card).y == 70, "scrolled out of sight: held at the top edge")
    }

    @Test func withNoRoomEitherSideTheCardGoesBelowOrAbove() {
        let card = CGSize(width: 320, height: 250)
        // Day view: one block the width of the sheet.
        let sheet = CGRect(x: 0, y: 58, width: 860, height: 742)
        let wide = CGRect(x: 56, y: 200, width: 794, height: 50)
        #expect(CardPlacement.place(event: wide, container: sheet, card: card) == CGPoint(x: 293, y: 258), "under the block, centred on it")
        let low = CGRect(x: 56, y: 600, width: 794, height: 50)
        #expect(CardPlacement.place(event: low, container: sheet, card: card) == CGPoint(x: 293, y: 342), "near the bottom it goes above")
        // 3 days in a 620 pt window: the middle column has room on neither side.
        let narrow = CGRect(x: 0, y: 58, width: 620, height: 742)
        let middle = CGRect(x: 243, y: 300, width: 183, height: 50)
        #expect(CardPlacement.place(event: middle, container: narrow, card: card) == CGPoint(x: 174.5, y: 358), "below the middle column")
        // Neither below nor above fits: held at the side as before.
        let tall = CGRect(x: 56, y: 100, width: 794, height: 600)
        #expect(CardPlacement.place(event: tall, container: sheet, card: card) == CGPoint(x: 528, y: 100))
        // A block that has room beside it still gets the side.
        let first = CGRect(x: 56, y: 300, width: 183, height: 50)
        #expect(CardPlacement.place(event: first, container: narrow, card: card) == CGPoint(x: 247, y: 300), "room at the right, as before")
    }
}

@MainActor
@Suite struct CalendarPeriodModelTests {
    @Test func spansKeepTheShownDayAndAreRemembered() async {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), defaults: defaults, clock: { snapshotNow })
        await model.refresh()
        #expect(model.span == .week && model.showsToday)
        model.moveFocus(days: 1)
        model.setSpan(.month)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-01" && LocalTime.dayString(model.focusDay) == "2026-11-27")
        #expect(model.title == "November 2026" && model.showsToday)
        model.setSpan(.day)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-27", "the focused day stays in view")
        #expect(!model.showsToday)
        model.setSpan(.week)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-23")
        model.setSpan(.month)
        let again = CalendarModel(source: nil, defaults: defaults, clock: { snapshotNow })
        #expect(again.span == .month, "the view is kept between launches")
        #expect(CalendarModel(clock: { snapshotNow }).span == .week, "with nothing saved it is the week")
    }

    @Test func aMonthIsLoadedWhole() async {
        let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
        await model.refresh()
        model.setSpan(.month)
        model.step(2)
        // The step fetches on its own; give that fetch its turn (up to two seconds, as the whole suite runs at once).
        for _ in 0..<200 where !model.periodIsLoaded { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(model.title == "January 2027")
        let range = model.loadedRange!
        #expect(range.from <= model.days.first! && range.to >= LocalTime.calendar.date(byAdding: .day, value: 1, to: model.days.last!)!)
        #expect(model.periodIsLoaded)
    }

    @Test func aNarrowWindowShowsThreeDaysFromTheFocus() async {
        let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
        await model.refresh()
        model.setNarrow(true)
        #expect(model.span == .threeDays && model.title == "26 – 28 November 2026")
        model.setSpan(.week)
        #expect(model.span == .threeDays, "W means 3 days in a narrow window")
        model.step(1)
        #expect(model.title == "29 Nov – 1 Dec 2026")
        model.setNarrow(false)
        #expect(model.span == .week && model.title == "23 – 29 November 2026")
    }

    @Test func focusMovesByDaysAndStepsAtTheEdge() async {
        let (model, _) = await makeCalendar()
        model.moveFocus(days: 3)
        #expect(LocalTime.dayString(model.focusDay) == "2026-11-29" && model.title == "23 – 29 November 2026")
        model.moveFocus(days: 1)
        #expect(LocalTime.dayString(model.focusDay) == "2026-11-30" && model.title == "30 Nov – 6 Dec 2026", "leaving Sunday steps the week")
        model.moveFocus(days: -1)
        #expect(model.title == "23 – 29 November 2026")
        model.step(1)
        #expect(LocalTime.dayString(model.focusDay) == "2026-12-06", "the focus moves with the period")
        model.setSpan(.month)
        model.moveFocus(days: -7)
        #expect(LocalTime.dayString(model.focusDay) == "2026-11-29" && model.title == "November 2026")
        model.showDay(at(4, 0))
        #expect(model.span == .day && LocalTime.dayString(model.periodStart) == "2026-11-27")
    }

    @Test func upAndDownWalkTheFocusedDaysEvents() async {
        let (model, _) = await makeCalendar()
        model.moveFocus(days: 1)
        let walk: [Int] = [1, 1, 1, 1, 1, -1]
        var seen: [String?] = []
        for step in walk {
            model.selectAdjacent(step)
            // One that can be changed opens as its form; one with guests shows its card.
            seen.append(model.form?.editing?.title ?? model.selected?.title)
        }
        #expect(seen == ["Fernhill invoice due", "Gym", "Marek's birthday drinks", "Dinner at Jonah's", "Dinner at Jonah's", "Marek's birthday drinks"])
    }

    @Test func steppingKeepsTheScrollAndTodayMovesIt() async {
        let (model, _) = await makeCalendar()
        model.step(1)
        #expect(model.scrollTarget == nil, "a step keeps the grid where it was")
        model.showToday()
        #expect(model.scrollTarget?.hour == CalendarModel.initialScrollHour(now: snapshotNow))
        model.scrolled()
        #expect(model.scrollTarget == nil)
        #expect(abs(CalendarModel.initialScrollHour(now: snapshotNow) - (14 + 10.0 / 60 - 2)) < 0.001)
        #expect(CalendarModel.initialScrollHour(now: sydney(2026, 11, 26, 1)) == 0)
    }

    @Test func theClockTurnsTheDayOver() async {
        var now = sydney(2026, 11, 29, 23, 59)
        let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { now })
        await model.refresh()
        #expect(model.showsToday)
        let before = model.minute
        now = sydney(2026, 11, 30, 0, 1)
        model.tick()
        #expect(model.minute == before + 1)
        #expect(!model.showsToday, "Monday is in the next week, so Today lights up")
        #expect(LocalTime.dayString(model.focusDay) == "2026-11-29", "the period stays put and so does a focus outside it")
        model.showToday()
        #expect(LocalTime.dayString(model.focusDay) == "2026-11-30" && model.showsToday)
        #expect(!model.returned(awaySince: now.addingTimeInterval(-60)), "a minute away fetches nothing")
        #expect(model.returned(awaySince: now.addingTimeInterval(-600)))
    }

    @Test func theStatusLineSaysWhatIsWrongInPlainWords() async {
        let slow = CalendarModel(source: SlowSource(), clock: { snapshotNow })
        let fetching = Task { await slow.refresh() }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(slow.statusLine == .fetching)
        await fetching.value
        #expect(slow.statusLine == nil, "a normal week says nothing")

        let (model, source) = await makeCalendar()
        #expect(model.statusLine == nil)
        model.step(3)
        #expect(model.statusLine == .empty)
        #expect(CalendarModel.emptyWords(.week) == "Nothing this week")
        model.step(-3)
        source.failFetches("The network connection was lost.")
        await model.refresh()
        #expect(model.statusLine == .failed(reason: "The network connection was lost.", savedAt: snapshotNow))
        #expect(CalendarModel.failureWords(reason: "x", savedAt: sydney(2026, 11, 26, 9, 40), now: snapshotNow)
            == "Couldn't reach Google Calendar. Showing what was saved at 9:40 am.")
        #expect(model.events.contains { $0.title == "Cookout" }, "what was saved stays on show")
    }
}

@MainActor
@Suite struct CalendarDragTests {
    @Test func aDragOnEmptyTimeSnapsToQuarterHours() {
        let day = at(1, 0)
        func slot(_ a: CGFloat, _ b: CGFloat) -> (String, String) {
            let (start, end) = CalendarModel.slot(fromY: a, toY: b, day: day, hourHeight: 50)
            return (clockTime(start), LocalTime.dayString(end) == LocalTime.dayString(day) ? clockTime(end) : "next \(clockTime(end))")
        }
        #expect(slot(750, 825) == ("3:00 pm", "4:30 pm"))
        #expect(slot(752, 830) == ("3:00 pm", "4:30 pm"), "both ends snap to the quarter hour")
        #expect(slot(825, 750) == ("3:00 pm", "4:30 pm"), "dragging upward works")
        #expect(slot(750, 753) == ("3:00 pm", "3:15 pm"), "at least 15 minutes")
        #expect(slot(1190, 1400) == ("11:45 pm", "next 12:00 am"), "kept inside the day")
        #expect(slot(-40, 10) == ("12:00 am", "12:15 am"))
    }

    @Test func aDrawnEventOpensTheFormAndEscCallsItOff() async {
        let (model, _) = await makeCalendar()
        let day = at(1, 0)
        model.sketchChanged(day: day, fromY: 750, toY: 825, hourHeight: 50)
        #expect(model.sketch != nil && model.form == nil, "nothing is written while drawing")
        model.sketchEnded()
        #expect(model.form?.start == at(1, 15) && model.form?.end == at(1, 16, 30))
        model.closeForm()

        model.sketchChanged(day: day, fromY: 750, toY: 825, hourHeight: 50)
        model.form = nil
        #expect(model.escape(), "Esc calls off the drag first")
        #expect(model.sketch == nil)
        model.sketchChanged(day: day, fromY: 750, toY: 900, hourHeight: 50)
        #expect(model.sketch == nil, "the rest of that drag does nothing")
        model.sketchEnded()
        #expect(model.form == nil)
        model.sketchChanged(day: day, fromY: 300, toY: 350, hourHeight: 50)
        #expect(model.sketch != nil, "the next drag works")
        model.openNew(at: at(2, 9), until: at(2, 9, 45))
        #expect(model.form?.end == at(2, 9, 45))
    }

    @Test func proposedTimesForMovesAndResizes() async {
        let (model, _) = await makeCalendar()
        let cookout = model.events.first { $0.title == "Cookout" }!
        func move(_ w: CGFloat, _ h: CGFloat, _ kind: CalendarModel.MoveKind = .move) -> (Date, Date) {
            let p = CalendarModel.proposed(for: cookout, translation: CGSize(width: w, height: h), columnWidth: 100, hourHeight: 50, days: model.days, kind: kind)
            return (p.start, p.end)
        }
        #expect(move(100, -50) == (at(6, 11), at(6, 14)), "a column right and an hour up, the length kept")
        #expect(move(400, 0).0 == at(6, 12), "kept inside the week")
        #expect(move(-140, 20) == (at(4, 12, 30), at(4, 15, 30)), "down 24 minutes snaps to 30")
        #expect(move(0, 1, .resize) == (at(5, 12), at(5, 15)), "a twitch changes nothing")
        #expect(move(0, -1000, .resize) == (at(5, 12), at(5, 12, 15)), "at least 15 minutes")
        #expect(move(0, 5000, .resize).1 == at(6, 0), "never past midnight")
    }

    @Test func aMoveIsWrittenAndUndoPutsItBack() async {
        let (model, source) = await makeCalendar()
        var toasts: [String] = []
        var undo: (() -> Void)?
        model.toast = { text, _, _, run in toasts.append(text); if let run { undo = run } }
        let cookout = model.events.first { $0.title == "Cookout" }!
        #expect(await model.move(cookout, start: at(5, 15), end: at(5, 18)))
        #expect(toasts.last == "Moved to Sat 3 pm")
        #expect(model.events.first { $0.id == cookout.id }?.start == at(5, 15))
        var stored = try? await source.events(in: [SampleCalendarSource.personal], from: at(0, 0), to: at(7, 0))
        #expect(stored?.first { $0.id == cookout.id }?.start == at(5, 15), "written to the calendar")
        undo?()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(model.events.first { $0.id == cookout.id }?.start == at(5, 12))
        stored = try? await source.events(in: [SampleCalendarSource.personal], from: at(0, 0), to: at(7, 0))
        #expect(stored?.first { $0.id == cookout.id }?.start == at(5, 12), "Undo wrote the old time back")
        #expect(await model.move(cookout, start: at(5, 12), end: at(5, 16)))
        #expect(toasts.last == "Now 12 to 4 pm")
        let checkIn = model.events.first { $0.title == "Fernhill rebrand check-in" }!
        #expect(!(await model.move(checkIn, start: at(1, 11), end: at(1, 12))), "an event with guests is not moved here")
    }

    @Test func aFetchDuringTheUndoTimeKeepsTheNewTimes() async {
        let source = await StaleSource(now: snapshotNow)
        let model = CalendarModel(source: source, clock: { snapshotNow })
        await model.refresh()
        let cookout = model.events.first { $0.title == "Cookout" }!
        await model.move(cookout, start: at(5, 15), end: at(5, 18))
        await model.refresh()
        #expect(model.events.first { $0.id == cookout.id }?.start == at(5, 15), "an old fetch does not snap it back")
    }

    @Test func aRefusedMovePutsTheEventBack() async {
        let model = CalendarModel(source: RefusingSource(), clock: { snapshotNow })
        await model.refresh()
        var toasts: [String] = []
        model.toast = { text, _, _, _ in toasts.append(text) }
        let cookout = model.events.first { $0.title == "Cookout" }!
        #expect(!(await model.move(cookout, start: at(5, 15), end: at(5, 18))))
        #expect(model.events.first { $0.id == cookout.id }?.start == at(5, 12))
        #expect(toasts.last == "Couldn't move it: Google said no")
    }

    @Test func aDragLetGoWritesAndEscCallsItOff() async {
        let (model, _) = await makeCalendar()
        let cookout = model.events.first { $0.title == "Cookout" }!
        model.moveChanged(cookout, translation: CGSize(width: 0, height: 100), columnWidth: 100, hourHeight: 50, kind: .move)
        #expect(model.moving?.start == at(5, 14))
        #expect(model.escape() && model.moving == nil)
        model.moveChanged(cookout, translation: CGSize(width: 0, height: 150), columnWidth: 100, hourHeight: 50, kind: .move)
        #expect(model.moving == nil, "the rest of a called-off drag does nothing")
        await model.moveEnded()
        #expect(model.events.first { $0.id == cookout.id }?.start == at(5, 12))
        model.moveChanged(cookout, translation: CGSize(width: 0, height: 100), columnWidth: 100, hourHeight: 50, kind: .move)
        await model.moveEnded()
        #expect(model.events.first { $0.id == cookout.id }?.start == at(5, 14))
        let lecture = model.events.first { $0.title == "Economics lecture" }!
        model.moveChanged(lecture, translation: CGSize(width: 0, height: 100), columnWidth: 100, hourHeight: 50, kind: .move)
        #expect(model.moving == nil, "a view-only event never moves")
    }

    @Test func aChangeOffersUndo() async {
        let (model, _) = await makeCalendar()
        var undo: (() -> Void)?
        var toasts: [(String, String?)] = []
        model.toast = { text, action, _, run in toasts.append((text, action)); if let run { undo = run } }
        let dinner = model.events.first { $0.title == "Dinner at Jonah's" }!
        model.openEdit(dinner)
        model.form?.title = "Dinner at Bronte"
        model.setFormStart(at(4, 19))
        await model.save()
        #expect(toasts.last?.0 == "Event changed" && toasts.last?.1 == "Undo")
        #expect(model.events.first { $0.id == dinner.id }?.start == at(4, 19))
        undo?()
        try? await Task.sleep(for: .milliseconds(80))
        let back = model.events.first { $0.id == dinner.id }
        #expect(back?.title == "Dinner at Jonah's" && back?.start == at(4, 18, 30) && back?.end == at(4, 21))
    }
}

@MainActor
@Suite struct EventFormTests {
    @Test func timesKeepTheirLengthAndAnEarlyEndIsClamped() async {
        let (model, _) = await makeCalendar()
        model.openNew(at: at(4, 9), until: at(4, 10, 30))
        #expect(model.form?.isDirty == false)
        model.setFormStart(at(4, 13))
        #expect(model.form?.end == at(4, 14, 30), "the length stays")
        model.setFormEnd(at(4, 12))
        #expect(model.form?.end == at(4, 13, 15), "an end before the start becomes 15 minutes after it")
        #expect(model.form?.isDirty == true)
        model.setFormDay(at(5, 0))
        #expect(model.form?.start == at(5, 13) && model.form?.end == at(5, 13, 15))
        model.setFormAllDay(true)
        #expect(model.form.map { LocalTime.calendar.isDate($0.start, inSameDayAs: $0.end) } == true, "all day keeps the same last day")
        model.setFormAllDay(false)
        #expect(model.form.map { $0.end > $0.start } == true, "and off again it has a length")
    }

    @Test func theLastLengthIsUsedNextTime() async {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), defaults: defaults, clock: { snapshotNow })
        await model.refresh()
        model.openNew(at: at(4, 9))
        #expect(model.form?.end == at(4, 10), "an hour to begin with")
        model.setFormLength(1800)
        model.closeForm()
        model.openNew(at: at(4, 9))
        #expect(model.form?.end == at(4, 9, 30))
        let again = CalendarModel(source: nil, defaults: defaults, clock: { snapshotNow })
        #expect(again.defaultLength == 1800, "kept between launches")
    }

    @Test func aChangedFormStaysOpenOnAClickOutside() async {
        let (model, _) = await makeCalendar()
        model.openNew(at: at(4, 9))
        model.form?.error = "Something"
        #expect(model.form?.isDirty == false, "the error line is not a change")
        #expect(model.closeFormIfUnchanged() && model.form == nil)
        model.openNew(at: at(4, 9))
        model.form?.title = "Lunch"
        #expect(!model.closeFormIfUnchanged() && model.form != nil)
    }
}

@MainActor
@Suite struct CalendarKeyTests {
    private func makeBoth() async -> AppModel {
        let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
        calendar.deleteGrace = .seconds(5)
        let model = AppModel(service: sample, calendar: calendar, clock: { snapshotNow })
        model.autoDraft = false
        model.apply(sample.current)
        await calendar.refresh()
        model.show(.calendar)
        return model
    }

    @Test func theCommandBarWorksOnTheCalendarSide() async {
        let model = await makeBoth()
        #expect(model.handle(.commandK, typing: false))
        #expect(model.commandOpen)
        #expect(!model.commandItems.contains { $0.action == .archive }, "nothing acts on an unseen email from here")
        #expect(model.handle(.escape, typing: true))
        #expect(!model.commandOpen && model.mode == .calendar)
        model.openCommandBar()
        let first = model.commandItems.first!
        #expect(model.handle(.returnKey, typing: true))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!model.commandOpen)
        if case .open(let key) = first.action {
            #expect(model.mode == .mail && model.openKey == key, "an email picked from the calendar opens on the mail side")
        }
    }

    @Test func lettersArrowsAndReturnDriveTheCalendar() async {
        let model = await makeBoth()
        #expect(model.handle(.right, typing: false))
        #expect(model.handle(.n, typing: false))
        #expect(model.calendar.form?.start == at(4, 9), "N makes an event on the focused day at 9 am")
        #expect(model.handle(.escape, typing: false) && model.calendar.form == nil)
        #expect(model.handle(.left, typing: false) && model.handle(.n, typing: false))
        #expect(model.calendar.form?.start == at(3, 14, 30), "today it starts at the next half hour")
        model.calendar.closeForm()
        #expect(model.handle(.m, typing: false) && model.calendar.span == .month)
        #expect(model.handle(.down, typing: false))
        #expect(LocalTime.dayString(model.calendar.focusDay) == "2026-12-03", "Down in Month is a week on")
        #expect(model.handle(.d, typing: false) && model.calendar.span == .day)
        #expect(model.handle(.commandRightBracket, typing: false) && LocalTime.dayString(model.calendar.periodStart) == "2026-12-04")
        #expect(model.handle(.w, typing: false) && model.handle(.t, typing: false) && model.calendar.showsThisWeek)

        let cookout = model.calendar.events.first { $0.title == "Cookout" }!
        model.calendar.selected = cookout
        #expect(model.handle(.returnKey, typing: false))
        #expect(model.calendar.form?.editing?.id == cookout.id, "Return opens Change")
        model.calendar.closeForm()
        model.calendar.selected = model.calendar.events.first { $0.title == "Economics lecture" }
        #expect(model.handle(.returnKey, typing: false))
        #expect(model.toast?.text == "This one can only be changed in Google Calendar.")
    }

    @Test func deleteKeyDeletesWithUndoAndLeavesGuestsAlone() async {
        let model = await makeBoth()
        let checkIn = model.calendar.events.first { $0.title == "Fernhill rebrand check-in" }!
        model.calendar.selected = checkIn
        #expect(!model.handle(.delete, typing: false))
        #expect(model.calendar.events.contains { $0.id == checkIn.id }, "an event with guests is not deleted here")
        let cookout = model.calendar.events.first { $0.title == "Cookout" }!
        model.calendar.selected = cookout
        #expect(model.handle(.delete, typing: false))
        #expect(!model.calendar.events.contains { $0.id == cookout.id })
        #expect(model.toast?.action == "Undo")
        #expect(model.handle(.commandZ, typing: false))
        #expect(model.calendar.events.contains { $0.id == cookout.id })
        #expect(!model.handle(.delete, typing: true), "Backspace in a field is the field's")
    }
}

@MainActor
@Suite struct CalendarOpeningScrollTests {
    @Test func anEventShownBeforeTheGridIsThereIsWhereItOpens() async {
        let (model, _) = await makeCalendar()
        model.show(at(8, 10, 30))
        #expect(model.takeOpeningHour() == 9.5, "an hour before the event")
        #expect(model.scrollTarget == nil, "taken, so it is not scrolled twice")
        #expect(model.takeOpeningHour() == 7, "a week without today, with no scroll kept, opens at 7 am")
    }
}

@MainActor
@Suite struct EventFormOpenAndDiscardTests {
    @Test func formOpenAndEditingIDFollowTheForm() async {
        let (model, _) = await makeCalendar()
        #expect(!model.formOpen && model.editingID == nil)
        model.openNew(at: at(4, 9))
        #expect(model.formOpen && model.editingID == nil)
        model.form = nil
        #expect(!model.formOpen, "a direct write is followed too")
        let dinner = model.events.first { $0.title == "Dinner at Jonah's" }!
        model.openEdit(dinner)
        #expect(model.formOpen && model.editingID == dinner.id)
        model.closeForm()
        #expect(!model.formOpen && model.editingID == nil)
    }

    @Test func aTypedFormIsNeverReplaced() async {
        let (model, _) = await makeCalendar()
        model.openNew(at: at(4, 9))
        model.form?.title = "Fernhill call"
        let typed = model.form
        let refused = model.refusedSerial
        model.openNew(at: at(5, 10))
        #expect(model.form == typed, "a new one does not replace typing")
        #expect(model.refusedSerial == refused + 1, "the card is told to shake")
        let dinner = model.events.first { $0.title == "Dinner at Jonah's" }!
        model.openEdit(dinner)
        #expect(model.form == typed)
        #expect(!model.closeFormIfUnchanged(), "a click outside leaves it")
        #expect(model.refusedSerial == refused + 3)
        model.closeForm()
        model.openNew(at: at(4, 9))
        model.openNew(at: at(5, 10))
        #expect(model.form?.start == at(5, 10), "an untouched form is replaced")
    }

    @Test func changingAnEventClosesItsCard() async {
        let (model, _) = await makeCalendar()
        let dinner = model.events.first { $0.title == "Dinner at Jonah's" }!
        model.selected = dinner
        model.openEdit(dinner)
        #expect(model.selected == nil && model.editingID == dinner.id)
    }

    @Test func discardingTypingOffersItBack() async {
        let (model, _) = await makeCalendar()
        var toasts: [(String, String?)] = []
        var undo: (() -> Void)?
        model.toast = { text, action, _, run in toasts.append((text, action)); undo = run }
        model.openNew(at: at(4, 9))
        model.discardForm()
        #expect(model.form == nil && toasts.isEmpty, "an untouched form just closes")
        model.openNew(at: at(4, 9))
        model.form?.title = "Fernhill call"
        model.form?.location = "Studio"
        model.form?.reminder = .tenMinutes
        model.setFormLength(1800)
        let typed = model.form
        #expect(model.escape(), "Esc discards")
        #expect(model.form == nil)
        #expect(toasts.last?.0 == "Event not added" && toasts.last?.1 == "Undo")
        undo?()
        #expect(model.form == typed, "Undo brings back every value typed")
        let dinner = model.events.first { $0.title == "Dinner at Jonah's" }!
        model.closeForm()
        model.openEdit(dinner)
        model.form?.title = "Dinner at Bronte"
        model.discardForm()
        #expect(toasts.last?.0 == "Change not saved")
    }

    @Test func aRepeatingAddDoesNotDimTheGrid() async {
        let (model, _) = await makeCalendar()
        model.openNew(at: at(4, 9))
        model.form?.title = "Standup"
        model.form?.repeatRule = .weekly
        await model.save()
        // The fetch that brings the rest of the repeats runs with the period already loaded, so the line never says fetching.
        #expect(model.periodIsLoaded)
        #expect(model.statusLine != .fetching)
    }
}
