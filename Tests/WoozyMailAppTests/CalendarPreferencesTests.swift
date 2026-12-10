// Tests the Calendar page's choices wired to behaviour: the week's first day, the span the calendar opens on, a new event's length, start hour and calendar, the hour a day opens at, and the 24-hour clock in the event blocks and Home; each default is what the app did before.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

private func sydney(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    LocalTime.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func day(_ date: Date) -> String { LocalTime.dayString(date) }

@MainActor
private func makeCalendar(_ prefs: Preferences? = nil, defaults: UserDefaults? = nil) async -> CalendarModel {
    let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), defaults: defaults, clock: { snapshotNow })
    model.deleteGrace = .zero
    model.preferences = prefs ?? Preferences()
    await model.refresh()
    return model
}

@MainActor
private func makeApp(defaults: UserDefaults? = nil) async -> AppModel { await makeAppAndService(defaults: defaults).0 }

@MainActor
private func makeAppAndService(defaults: UserDefaults? = nil) async -> (AppModel, SampleMailService) {
    let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let projects = ProjectsModel(source: SampleProjects(now: snapshotNow), planner: SampleProjectPlanner(), clock: { snapshotNow })
    let model = AppModel(service: sample, calendar: calendar, projects: projects, clock: { snapshotNow }, defaults: defaults)
    model.autoDraft = false
    await calendar.refresh()
    model.apply(sample.current)
    return (model, sample)
}

private func freshDefaults() -> UserDefaults { UserDefaults(suiteName: "woozy-calendar-prefs-tests-\(UUID().uuidString)")! }

// MARK: - Week starts on

@MainActor
@Suite struct WeekStartTests {
    // Wednesday 25 November 2026.
    private let wednesday = sydney(2026, 11, 25, 9)

    @Test func mondayIsTheDefaultAndWhatTheCalendarAlwaysDid() async {
        let model = await makeCalendar()
        #expect(model.preferences.weekStart == .monday)
        #expect(day(CalendarPeriod.start(of: .week, containing: wednesday)) == "2026-11-23")
        #expect(day(CalendarModel.monday(of: wednesday)) == "2026-11-23")
        #expect(day(model.weekStart) == "2026-11-23")
        #expect(model.days.count == 7 && day(model.days[0]) == "2026-11-23" && day(model.days[6]) == "2026-11-29")
        #expect(day(model.monthGrid[0]) == "2026-10-26")
        #expect(WeekStart.monday.columnNames == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"])
        #expect(WeekStart.monday.columnInitials == ["M", "T", "W", "T", "F", "S", "S"])
    }

    @Test func aSundayWeekBeginsOnTheSundayBeforeAWednesday() {
        #expect(day(CalendarPeriod.start(of: .week, containing: wednesday, weekStart: .sunday)) == "2026-11-22")
        #expect(day(WeekStart.sunday.firstDay(of: sydney(2026, 11, 22, 23, 30))) == "2026-11-22", "a Sunday is its own week's first day")
        #expect(day(WeekStart.sunday.firstDay(of: sydney(2026, 11, 28, 1))) == "2026-11-22", "Saturday is the week's last")
        #expect(day(WeekStart.sunday.firstDay(of: sydney(2026, 11, 29, 1))) == "2026-11-29", "the next Sunday starts the next week")
        let days = CalendarPeriod.days(start: CalendarPeriod.start(of: .week, containing: wednesday, weekStart: .sunday), span: .week, weekStart: .sunday)
        #expect(days.map(day) == ["2026-11-22", "2026-11-23", "2026-11-24", "2026-11-25", "2026-11-26", "2026-11-27", "2026-11-28"])
        #expect(WeekStart.sunday.columnNames == ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"])
        #expect(WeekStart.sunday.columnInitials == ["S", "M", "T", "W", "T", "F", "S"])
    }

    @Test func aSaturdayWeekBeginsOnTheSaturdayBefore() {
        #expect(day(CalendarPeriod.start(of: .week, containing: wednesday, weekStart: .saturday)) == "2026-11-21")
        #expect(WeekStart.saturday.columnNames.first == "Sat" && WeekStart.saturday.columnNames.last == "Fri")
    }

    @Test func theMonthGridsFirstColumnIsTheWeeksFirstDay() {
        // 1 November 2026 is a Sunday.
        let november = sydney(2026, 11, 1)
        for (start, first) in [(WeekStart.monday, "2026-10-26"), (.sunday, "2026-11-01"), (.saturday, "2026-10-31")] {
            let grid = CalendarPeriod.days(start: november, span: .month, weekStart: start)
            #expect(grid.count == 42)
            #expect(day(grid[0]) == first)
            #expect(LocalTime.calendar.component(.weekday, from: grid[0]) == start.firstWeekday)
            #expect(LocalTime.calendar.component(.weekday, from: grid[35]) == start.firstWeekday)
        }
    }

    @Test func theDateCardsMonthStartsOnTheSameDay() {
        func firstRow(_ start: WeekStart) -> [String] {
            MonthGrid.weeks(containing: sydney(2026, 12, 10), firstWeekday: start.firstWeekday)[0].map(\.day)
        }
        // December 2026 begins on a Tuesday.
        #expect(firstRow(.monday)[0] == "2026-11-30")
        #expect(firstRow(.sunday)[0] == "2026-11-29")
        #expect(firstRow(.saturday)[0] == "2026-11-28")
        let weeks = MonthGrid.weeks(containing: sydney(2026, 12, 10), firstWeekday: 1)
        #expect(weeks.count == 6 && weeks.allSatisfy { $0.count == 7 })
        #expect(MonthGrid.weeks(containing: sydney(2026, 12, 10)) == MonthGrid.weeks(containing: sydney(2026, 12, 10), firstWeekday: 2), "Monday unless asked")
    }

    @Test func aStoreHandedInAtLaunchAnchorsTheWeek() async {
        let prefs = Preferences()
        prefs.weekStart = .sunday
        let model = await makeCalendar(prefs)
        #expect(day(model.periodStart) == "2026-11-22")
        #expect(day(model.weekStart) == "2026-11-22")
        #expect(model.isAligned)
        #expect(model.weekTitle == "22 – 28 November 2026")
        #expect(day(model.monthGrid[0]) == "2026-11-01")
        #expect(day(model.focusDay) == "2026-11-26", "the day the keys act on is still today")
    }

    @Test func steppingAWeekStillMovesSevenDays() async {
        let prefs = Preferences()
        prefs.weekStart = .sunday
        let model = await makeCalendar(prefs)
        model.step(1)
        #expect(day(model.periodStart) == "2026-11-29")
        #expect(model.weekTitle == "29 Nov – 5 Dec 2026")
        #expect(day(model.focusDay) == "2026-12-03", "Thursday stays Thursday")
        model.step(-2)
        #expect(day(model.periodStart) == "2026-11-15")
        model.showToday()
        #expect(day(model.periodStart) == "2026-11-22" && model.showsToday)
    }

    @Test func theLittleMonthsArrowsLandOnAWeekThatBeginsOnTheFirstDay() async {
        let prefs = Preferences()
        prefs.weekStart = .saturday
        let model = await makeCalendar(prefs)
        model.stepMonth(1)
        #expect(LocalTime.calendar.component(.weekday, from: model.periodStart) == 7)
    }

    @Test func changingItWhileTheWeekIsOnShowReAnchorsIt() async {
        let app = await makeApp()
        let model = app.calendar
        #expect(day(model.periodStart) == "2026-11-23")
        app.preferences.weekStart = .sunday
        #expect(day(model.periodStart) == "2026-11-22")
        #expect(day(model.focusDay) == "2026-11-26")
        #expect(model.isAligned && model.showsToday)
        #expect(model.days.count == 7 && day(model.days[0]) == "2026-11-22")
        app.preferences.weekStart = .saturday
        #expect(day(model.periodStart) == "2026-11-21")
        app.preferences.weekStart = .monday
        #expect(day(model.periodStart) == "2026-11-23")
        #expect(model.weekTitle == "23 – 29 November 2026")
    }

    @Test func changingItInDayOrMonthLeavesThePeriodAndRedrawsTheGrid() async {
        let app = await makeApp()
        let model = app.calendar
        model.setSpan(.day)
        let before = model.periodStart
        app.preferences.weekStart = .sunday
        #expect(model.periodStart == before)
        model.setSpan(.month)
        #expect(day(model.periodStart) == "2026-11-01")
        #expect(day(model.days[0]) == "2026-11-01", "a Sunday grid starts on the 1st")
        app.preferences.weekStart = .monday
        #expect(day(model.days[0]) == "2026-10-26")
    }

    @Test func theNarrowThreeDaysStartAtTheFocusedDayWhateverTheWeekStart() async {
        let prefs = Preferences()
        prefs.weekStart = .sunday
        let model = await makeCalendar(prefs)
        model.setNarrow(true)
        #expect(model.span == .threeDays)
        #expect(day(model.periodStart) == "2026-11-26")
        #expect(model.days.count == 3)
    }

    @Test func theKeyIsWired() {
        #expect(Preferences.isWired(.weekStart))
    }
}

// MARK: - Opens on

@MainActor
@Suite struct CalendarOpensOnTests {
    @Test func lastUsedKeepsTheSpanTheCalendarWasLeftOn() async {
        let defaults = freshDefaults()
        defaults.set("month", forKey: "calendar.span")
        let model = await makeCalendar(defaults: defaults)
        #expect(model.chosenSpan == .month)
    }

    @Test func aFixedChoiceOpensOnThatSpanAndLeavesTheKeptOneAlone() async {
        for (choice, span) in [(CalendarOpensOn.day, CalendarSpan.day), (.week, .week), (.month, .month)] {
            let defaults = freshDefaults()
            defaults.set(span == .week ? "month" : "week", forKey: "calendar.span")
            let prefs = Preferences()
            prefs.calendarOpensOn = choice
            let model = await makeCalendar(prefs, defaults: defaults)
            #expect(model.chosenSpan == span, "\(choice)")
            #expect(model.span == span)
            #expect(defaults.string(forKey: "calendar.span") == (span == .week ? "month" : "week"), "the span last used is still there")
            #expect(day(model.periodStart) == day(CalendarPeriod.start(of: span, containing: snapshotNow)))
        }
    }

    @Test func theLaunchRestoreRespectsIt() async {
        let defaults = freshDefaults()
        let first = await makeApp(defaults: defaults)
        var saved = first.currentState
        saved.span = "month"
        saved.save(to: defaults)

        let kept = await makeApp(defaults: defaults)
        kept.restoreState()
        #expect(kept.calendar.chosenSpan == .month, "Where you left off")

        defaults.set("day", forKey: "prefs.calendarOpensOn")
        let fixed = await makeApp(defaults: defaults)
        fixed.restoreState()
        #expect(fixed.calendar.chosenSpan == .day, "a fixed choice wins over the saved span")
    }

    @Test func theKeyIsWired() {
        #expect(Preferences.isWired(.calendarOpensOn))
    }
}

// MARK: - New events

@MainActor
@Suite struct NewEventTests {
    // A day that isn't today: Tuesday 1 December 2026.
    private let tuesday = sydney(2026, 12, 1)

    @Test func theDefaultLengthIsTheLastOneUsedElseAnHour() async {
        let model = await makeCalendar()
        model.openNew(at: sydney(2026, 12, 1, 10))
        #expect(model.form?.end.timeIntervalSince(model.form!.start) == 3600)
        model.setFormLength(1800)
        model.closeForm()
        model.openNew(at: sydney(2026, 12, 1, 10))
        #expect(model.form?.end.timeIntervalSince(model.form!.start) == 1800, "the last length picked")
    }

    @Test func aFixedLengthIsUsedWhateverWasPickedLast() async {
        for (choice, minutes) in [(EventLength.thirty, 30), (.sixty, 60), (.ninety, 90), (.twoHours, 120)] {
            let prefs = Preferences()
            prefs.eventLength = choice
            let model = await makeCalendar(prefs)
            model.openNew(at: sydney(2026, 12, 1, 10))
            #expect(model.form?.end == sydney(2026, 12, 1, 10).addingTimeInterval(TimeInterval(minutes * 60)), "\(choice)")
            model.setFormLength(7200)
            model.closeForm()
            model.openNew(at: sydney(2026, 12, 1, 10))
            #expect(model.form?.end.timeIntervalSince(model.form!.start) == TimeInterval(minutes * 60), "picking a length in the form doesn't change the fixed one")
        }
    }

    @Test func aDragKeepsTheDraggedLength() async {
        let prefs = Preferences()
        prefs.eventLength = .twoHours
        let model = await makeCalendar(prefs)
        model.openNew(at: sydney(2026, 12, 1, 10), until: sydney(2026, 12, 1, 10, 45))
        #expect(model.form?.end == sydney(2026, 12, 1, 10, 45))
    }

    @Test func turningAllDayOffGivesTheNewEventLength() async {
        let prefs = Preferences()
        prefs.eventLength = .ninety
        let model = await makeCalendar(prefs)
        model.openNew(at: tuesday, until: nil)
        model.setFormAllDay(true)
        model.setFormAllDay(false)
        #expect(model.form?.end.timeIntervalSince(model.form!.start) == 5400)
    }

    @Test func anEmailsEventWithNoEndIsAnHourUnlessTheLengthIsFixed() async {
        let model = await makeCalendar()
        #expect(model.statedEventLength == 3600)
        model.preferences.eventLength = .thirty
        model.setFormLength(7200)
        #expect(model.statedEventLength == 1800)
        model.preferences.eventLength = .lastUsed
        #expect(model.statedEventLength == 3600, "the last length picked doesn't change an email's event")
    }

    @Test func theOneClickAddGetsTheFixedEndAsTheEmailStatesNone() async {
        let model = await makeCalendar()
        let timed = BriefEvent(title: "Site walk", date: "2026-12-01", time: "09:30", quote: "Tuesday 1 Dec, 9:30")
        #expect(model.withStatedEnd(timed) == timed, "the last length picked leaves the write's own hour")
        model.preferences.eventLength = .ninety
        #expect(model.withStatedEnd(timed).endTime == "11:00")
        var late = timed
        late.time = "23:00"
        #expect(model.withStatedEnd(late).endTime == "23:59", "never past its own day")
        var stated = timed
        stated.endTime = "10:00"
        #expect(model.withStatedEnd(stated) == stated, "an end the email states stands")
        let allDay = BriefEvent(title: "Census", date: "2026-12-01", quote: "1 Dec")
        #expect(model.withStatedEnd(allDay) == allDay)
    }

    @Test func theOneClickAddWritesAndShowsTheFixedLength() async {
        let key = "\(SampleMailService.freelance.id)/fernhill"
        for (choice, seconds) in [(EventLength.lastUsed, 3600.0), (.ninety, 5400)] {
            let (app, sample) = await makeAppAndService()
            app.preferences.eventLength = choice
            app.open(key)
            let stated = app.event(for: app.row(key)!)
            #expect(stated?.time == "10:30" && stated?.endTime == nil, "the email states a start and no end")
            await app.addToCalendar()
            app.apply(sample.current)
            let made = app.row(key)?.event
            #expect(made != nil, "\(choice): the email shows it was added")
            #expect(made?.event.endTime == (choice == .ninety ? "12:00" : nil), "\(choice): the end the write was given")
            let event = app.calendar.events.first { $0.eventID == made?.created.id }
            #expect(event?.end.timeIntervalSince(event!.start) == seconds, "\(choice): the event on the calendar")
            let prefilled = app.prefill(for: stated!, row: app.row(key)!)
            #expect(prefilled?.end.timeIntervalSince(prefilled!.start) == seconds, "\(choice): the form from the same email")
        }
    }

    @Test func aFixedLengthReachesTheClashCheck() async {
        let model = await makeCalendar()
        // Tuesday 24 November: the Design studio runs 1 to 4 pm, and nothing runs from noon to one.
        let walk = BriefEvent(title: "Site walk", date: "2026-11-24", time: "12:00", quote: "Tue 24 Nov")
        #expect(model.availability(for: walk) == "You're free then.")
        model.preferences.eventLength = .twoHours
        #expect(model.availability(for: walk)?.hasPrefix("Clashes with Design studio") == true)
    }

    @Test func theStartOnAnotherDayIsNineAmUnlessSettingsSaysElse() async {
        let model = await makeCalendar()
        #expect(model.defaultStart(on: tuesday) == sydney(2026, 12, 1, 9))
        model.preferences.newEventHour = 14
        #expect(model.defaultStart(on: tuesday) == sydney(2026, 12, 1, 14))
        model.preferences.newEventHour = 0
        #expect(model.defaultStart(on: tuesday) == sydney(2026, 12, 1, 0))
        #expect(model.defaultStart(on: snapshotNow) == CalendarModel.nextHalfHour(after: snapshotNow), "today is still the next half hour")
        model.preferences.newEventHour = 15
        model.clickEmpty(day: tuesday, at: nil)
        #expect(model.form?.start == sydney(2026, 12, 1, 15))
    }

    @Test func aDayOpensAtSevenAmUnlessSettingsSaysElse() async {
        let model = await makeCalendar()
        model.step(1)
        #expect(!model.showsToday)
        #expect(model.scrollHour == nil)
        #expect(model.appearHour == 7)
        model.preferences.dayStartsHour = 9
        #expect(model.appearHour == 9)
        model.scrollHour = 11
        #expect(model.appearHour == 11, "where the grid was scrolled still wins")
        model.scrollHour = nil
        model.showToday()
        #expect(model.appearHour == CalendarModel.initialScrollHour(now: snapshotNow), "a period holding today opens near now")
    }

    @Test func theHourChoicesAreWired() {
        for key in [Preferences.Key.eventLength, .newEventHour, .dayStartsHour, .newEventCalendar] {
            #expect(Preferences.isWired(key), "\(key)")
        }
    }
}

// MARK: - Which calendar

@MainActor
@Suite struct NewEventCalendarTests {
    @Test func theDefaultIsTodaysRule() async {
        let model = await makeCalendar()
        model.openNew(at: sydney(2026, 12, 1, 10))
        #expect(model.form?.calendarID == SampleCalendarSource.personal.id, "a click goes to the primary calendar")
        #expect(model.pickedCalendar == nil)
        #expect(model.home(forAccount: nil)?.id == SampleCalendarSource.personal.id)
        #expect(model.home(forAccount: SampleMailService.freelance.email)?.id == SampleCalendarSource.freelance.id, "an email goes to its own account's calendar")
    }

    @Test func aPickedCalendarTakesNewEvents() async {
        let prefs = Preferences()
        prefs.newEventCalendar = .picked(SampleCalendarSource.freelance.id)
        let model = await makeCalendar(prefs)
        #expect(model.pickedCalendar?.id == SampleCalendarSource.freelance.id)
        model.openNew(at: sydney(2026, 12, 1, 10))
        #expect(model.form?.calendarID == SampleCalendarSource.freelance.id)
        model.closeForm()
        #expect(model.home(forAccount: nil)?.id == SampleCalendarSource.freelance.id, "an email with no account of its own too")
        #expect(model.home(forAccount: SampleCalendarSource.account)?.id == SampleCalendarSource.personal.id,
                "an email's own account's calendar still comes first")
    }

    @Test func aPickThatIsViewOnlyOrGoneFallsBackToTodaysRule() async {
        let prefs = Preferences()
        prefs.newEventCalendar = .picked(SampleCalendarSource.uni.id)
        let model = await makeCalendar(prefs)
        #expect(model.pickedCalendar == nil, "view only")
        model.openNew(at: sydney(2026, 12, 1, 10))
        #expect(model.form?.calendarID == SampleCalendarSource.personal.id)
        model.closeForm()
        prefs.newEventCalendar = .picked("a-calendar-that-is-gone")
        #expect(model.pickedCalendar == nil)
        model.openNew(at: sydney(2026, 12, 1, 10))
        #expect(model.form?.calendarID == SampleCalendarSource.personal.id)
    }

    @Test func theSettingsRowListsTheCalendarsTheModelLoadedAndSaysSoWhenNone() async {
        let app = await makeApp()
        #expect(app.calendar.calendars.filter(\.canEdit).map(\.id).sorted() == ["alex@woozy.example", "freelance"])
        // Nothing loaded: the model of a calendar that never connected.
        let empty = CalendarModel(source: nil, clock: { snapshotNow })
        #expect(empty.calendars.isEmpty)
        #expect(!CalendarSettings.noCalendarsYet.isEmpty)
        #expect(empty.pickedCalendar == nil)
    }

    @Test func theKeyIsWired() {
        #expect(Preferences.isWired(.newEventCalendar))
    }
}

// MARK: - The clock

@MainActor
@Suite struct CalendarClockTests {
    @Test func twelveHourBlocksAreWhatTheyWere() {
        #expect(shortRange(sydney(2026, 11, 26, 7), sydney(2026, 11, 26, 8), style: .twelveHour) == "7 – 8 am")
        #expect(shortRange(sydney(2026, 11, 26, 10), sydney(2026, 11, 26, 12), style: .twelveHour) == "10 am – 12 pm")
        #expect(shortRange(sydney(2026, 11, 26, 18, 30), sydney(2026, 11, 26, 21), style: .twelveHour) == "6:30 – 9 pm")
        #expect(shortRange(sydney(2026, 11, 26, 7), sydney(2026, 11, 26, 8)) == "7 – 8 am", "12-hour unless the app says otherwise")
        #expect(shortClock(sydney(2026, 11, 26, 14), style: .twelveHour) == "2 pm")
        #expect(shortClock(sydney(2026, 11, 26, 14, 30), style: .twelveHour) == "2:30 pm")
        #expect(shortClock(sydney(2026, 11, 26, 0, 5), style: .twelveHour) == "12:05 am")
        #expect(shortClock(sydney(2026, 11, 26, 14, 30)) == "2:30 pm")
    }

    @Test func twentyFourHourBlocksUseTheClockFace() {
        #expect(shortRange(sydney(2026, 11, 26, 7), sydney(2026, 11, 26, 8), style: .twentyFourHour) == "07:00 – 08:00")
        #expect(shortRange(sydney(2026, 11, 26, 10), sydney(2026, 11, 26, 12), style: .twentyFourHour) == "10:00 – 12:00")
        #expect(shortRange(sydney(2026, 11, 26, 18, 30), sydney(2026, 11, 26, 21), style: .twentyFourHour) == "18:30 – 21:00")
        #expect(shortClock(sydney(2026, 11, 26, 14), style: .twentyFourHour) == "14:00")
        #expect(shortClock(sydney(2026, 11, 26, 14, 30), style: .twentyFourHour) == "14:30")
        #expect(shortClock(sydney(2026, 11, 26, 0, 5), style: .twentyFourHour) == "00:05")
    }

    @Test func theGutterTheStripAndTheFormAlreadyFollowTheStyle() {
        #expect(readableTime("13:00", style: .twelveHour) == "1 pm")
        #expect(readableTime("13:00", style: .twentyFourHour) == "13:00")
        #expect(readableTime("07:00", style: .twentyFourHour) == "07:00")
        #expect(Words.span(sydney(2026, 11, 26, 15), sydney(2026, 11, 26, 16, 30), style: .twentyFourHour) == "15:00 to 16:30")
        #expect(Words.clock(sydney(2026, 11, 26, 15, 30), style: .twentyFourHour) == "15:30")
        // A 24-hour time typed into the form reads either way.
        #expect(Words.parseClock("15:30", near: snapshotNow) == DateComponents(hour: 15, minute: 30))
    }
}
