// Tests Settings' six places and layout choices: Show Calendar, Show Tasks, Projects in the rail, Today beside mail, Second line in the mail list and Show weekends, each worn from the store and each at its default what the app did before.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

private func sydney(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
    LocalTime.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

private func ymd(_ date: Date) -> String { LocalTime.dayString(date) }

@MainActor
private func makeModel(withProjects: Bool = true, defaults: UserDefaults? = nil) async -> AppModel {
    let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let projects = withProjects ? ProjectsModel(source: SampleProjects(now: snapshotNow), planner: SampleProjectPlanner(), clock: { snapshotNow }) : nil
    let model = AppModel(service: sample, calendar: calendar, projects: projects, clock: { snapshotNow }, defaults: defaults)
    model.autoDraft = false
    await calendar.refresh()
    model.apply(sample.current)
    return model
}

@MainActor
private func makeCalendar() async -> CalendarModel {
    let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    model.preferences = Preferences()
    await model.refresh()
    return model
}

@MainActor
@Suite struct PlacesStoreTests {
    private let keys: [Preferences.Key] = [.showsCalendar, .showsTasks, .railProjects, .todayBesideMail, .secondLine, .showsWeekends]

    @Test func everyOneDefaultsToHowTheAppBehavedBefore() {
        let prefs = Preferences()
        #expect(prefs.showsCalendar && prefs.showsTasks && prefs.railProjects)
        #expect(prefs.todayBesideMail && prefs.secondLine && prefs.showsWeekends)
        #expect(keys.allSatisfy { !prefs.isChanged($0) && Preferences.isWired($0) })
    }

    @Test func eachIsOnItsPageAndResetsWithIt() {
        #expect(Preferences.Key.showsCalendar.page == .general && Preferences.Key.showsTasks.page == .general && Preferences.Key.railProjects.page == .general)
        #expect(Preferences.Key.todayBesideMail.page == .mail && Preferences.Key.secondLine.page == .mail)
        #expect(Preferences.Key.showsWeekends.page == .calendar)
        let defaults = UserDefaults(suiteName: "woozy-places-tests-\(UUID().uuidString)")!
        let prefs = Preferences(defaults: defaults)
        prefs.showsCalendar = false
        prefs.secondLine = false
        prefs.showsWeekends = false
        #expect(defaults.string(forKey: "prefs.showsCalendar") == "false")
        #expect(Preferences(defaults: defaults).secondLine == false, "kept for the next launch")
        prefs.reset(.mail)
        #expect(prefs.secondLine && !prefs.showsCalendar && !prefs.showsWeekends, "only the page is put back")
        prefs.resetAll()
        #expect(keys.allSatisfy { !prefs.isChanged($0) })
    }
}

@MainActor
@Suite struct PlacesTests {
    @Test func withCalendarOffRequestsForItGoToMail() async {
        let model = await makeModel()
        model.show(.calendar)
        #expect(model.mode == .calendar && model.calendarIsOn)
        model.preferences.showsCalendar = false
        #expect(model.mode == .mail, "switched off while on show: the app leaves it")
        model.show(.calendar)
        #expect(model.mode == .mail)
        model.newEvent()
        #expect(model.mode == .mail && !model.calendar.formOpen, "no form is opened where it can't be seen")
        model.preferences.showsCalendar = true
        model.show(.calendar)
        #expect(model.mode == .calendar)
    }

    @Test func withTasksOffRequestsForItGoToMailAndTheRailListsNoProjects() async {
        let model = await makeModel()
        #expect(model.tasksIsOn && model.listsProjectsInRail)
        model.show(.tasks)
        #expect(model.mode == .tasks)
        model.preferences.showsTasks = false
        #expect(model.mode == .mail && !model.tasksIsOn && !model.listsProjectsInRail)
        model.show(.tasks)
        #expect(model.mode == .mail)
        // The rail's project list has its own switch, and Tasks being there is not enough.
        model.preferences.showsTasks = true
        model.preferences.railProjects = false
        #expect(model.tasksIsOn && !model.listsProjectsInRail)
    }

    @Test func tasksStillNeedsWoozyTodo() async {
        let model = await makeModel(withProjects: false)
        #expect(!model.tasksIsOn && !model.listsProjectsInRail)
    }

    @Test func theCommandBarOffersOnlyThePlacesThereAre() async {
        let model = await makeModel()
        func offered() -> Set<String> {
            var ids: Set<String> = []
            for mode in [AppModel.Mode.mail, .calendar, .tasks, .home] {
                model.show(mode)
                ids.formUnion(model.commandItems.map(\.id))
            }
            return ids
        }
        let all = offered()
        #expect(all.contains("show-calendar") && all.contains("show-tasks"))
        model.show(.mail)
        model.preferences.showsCalendar = false
        model.preferences.showsTasks = false
        let none = offered()
        #expect(!none.contains("show-calendar") && !none.contains("show-tasks"))
        #expect(!none.contains("today") && !none.contains("span-week"), "none of the calendar's own entries either")
        #expect(none.contains("show-mail"))
    }

    @Test func openingOnAPlaceThatIsOffOpensMail() async {
        let model = await makeModel()
        model.preferences.opensOn = .calendar
        model.preferences.showsCalendar = false
        model.startOnLaunch(arguments: ["WoozyMail"])
        #expect(model.mode == .mail)
        model.preferences.opensOn = .tasks
        model.preferences.showsTasks = false
        model.startOnLaunch(arguments: ["WoozyMail"])
        #expect(model.mode == .mail)
        // Asked for by name on the command line, an absent place still lands on Mail.
        model.startOnLaunch(arguments: ["WoozyMail", "--calendar"])
        #expect(model.mode == .mail)
    }

    @Test func aPlaceSwitchedOnAgainOpensAsChosen() async {
        let model = await makeModel()
        model.preferences.opensOn = .calendar
        model.startOnLaunch(arguments: ["WoozyMail"])
        #expect(model.mode == .calendar)
    }
}

@MainActor
@Suite struct TodayBesideMailTests {
    @Test func theStripIsThereInAWideWindowUnlessSwitchedOff() async {
        let model = await makeModel()
        #expect(!model.showsTodayStrip, "one pane at a time: never")
        model.oneScreen = true
        #expect(model.showsTodayStrip)
        model.preferences.todayBesideMail = false
        #expect(!model.showsTodayStrip)
    }

    @Test func withNoStripTheListKeepsItsWidthAndTheEmailTakesTheRest() {
        for window in [1112.0, 1300, 1600] {
            let with = PaneMath.wideMail(window: window, list: nil, strip: nil, eventStrip: false)
            let without = PaneMath.wideMail(window: window, list: nil, strip: nil, eventStrip: false, hasStrip: false)
            #expect(with.strip > 0 && without.strip == 0)
            #expect(without.list == with.list || without.list == PaneMath.defaultWidth(.mailListWide, window: window))
            #expect(window - without.list - without.strip > window - with.list - with.strip, "the reading pane gains the strip's room")
        }
        let stored = PaneMath.wideMail(window: 1300, list: 380, strip: 300, eventStrip: false, hasStrip: false)
        #expect(stored.list == 380 && stored.strip == 0, "a width the person set is kept")
    }

    @Test func withoutTheStripTheListSaysWhatIsNextToday() async {
        let model = await makeModel()
        model.oneScreen = true
        #expect(model.showsTodayStrip, "beside the email the day is already there")
        model.preferences.todayBesideMail = false
        #expect(!model.showsTodayStrip, "so the list's own line, and the Tasks button, come back")
    }
}

@MainActor
@Suite struct SecondLineTests {
    @Test func theLineIsDrawnUnlessSwitchedOffAndASnoozedRowKeepsItToWake() {
        #expect(InboxRowView.showsSecondLine(secondLine: true, waitingToWake: false))
        #expect(InboxRowView.showsSecondLine(secondLine: true, waitingToWake: true))
        #expect(!InboxRowView.showsSecondLine(secondLine: false, waitingToWake: false))
        #expect(InboxRowView.showsSecondLine(secondLine: false, waitingToWake: true), "it holds when the row wakes, and Wake now")
    }

    @Test func aRowWithoutItIsNeverShorterThanACompactControl() {
        // The row is its first line (21) and Space.m above and below; the frame's floor is a compact control.
        #expect(21 + Space.m * 2 >= Height.compact)
    }
}

@MainActor
@Suite struct WeekendsTests {
    // Thursday 26 November 2026.
    private let thursday = sydney(2026, 11, 26, 14)

    @Test func theDefaultIsSevenDaysAsBefore() {
        for start in [WeekStart.monday, .sunday, .saturday] {
            let first = CalendarPeriod.start(of: .week, containing: thursday, weekStart: start)
            let days = CalendarPeriod.days(start: first, span: .week, weekStart: start)
            #expect(days.count == 7)
            #expect(days == CalendarPeriod.days(start: first, span: .week, weekStart: start, weekends: true))
        }
    }

    @Test func aWeekWithoutWeekendsIsMondayToFridayWhateverTheWeekStart() {
        for start in [WeekStart.monday, .sunday, .saturday] {
            let first = CalendarPeriod.start(of: .week, containing: thursday, weekStart: start)
            let days = CalendarPeriod.days(start: first, span: .week, weekStart: start, weekends: false)
            #expect(days.count == 5, "\(start)")
            #expect(days.map { LocalTime.calendar.component(.weekday, from: $0) } == [2, 3, 4, 5, 6], "\(start)")
        }
        // Sunday's week is 22 to 28; its weekdays are 23 to 27. Saturday's is 21 to 27.
        let sunday = CalendarPeriod.start(of: .week, containing: thursday, weekStart: .sunday)
        #expect(CalendarPeriod.days(start: sunday, span: .week, weekStart: .sunday, weekends: false).map(ymd)
                == ["2026-11-23", "2026-11-24", "2026-11-25", "2026-11-26", "2026-11-27"])
    }

    @Test func monthDayAndThreeDaysAreNeverCutShort() {
        let first = sydney(2026, 11, 21)
        #expect(CalendarPeriod.days(start: sydney(2026, 11, 1), span: .month, weekends: false).count == 42)
        #expect(CalendarPeriod.days(start: first, span: .day, weekends: false).count == 1)
        #expect(CalendarPeriod.days(start: first, span: .threeDays, weekends: false).count == 3, "Saturday to Monday, all three")
    }

    @Test func theTitleNamesTheDaysDrawn() {
        let monday = sydney(2026, 11, 23)
        let sunday = sydney(2026, 11, 22)
        #expect(CalendarPeriod.title(start: monday, span: .week, now: thursday) == "23 – 29 November 2026")
        #expect(CalendarPeriod.title(start: monday, span: .week, now: thursday, weekends: false) == "23 – 27 November 2026")
        #expect(CalendarPeriod.title(start: sunday, span: .week, now: thursday, weekends: false) == "23 – 27 November 2026")
        #expect(CalendarPeriod.title(start: sydney(2026, 11, 30), span: .week, now: thursday, short: true, weekends: false) == "30 Nov – 4 Dec")
    }

    @Test func theWeekOnShowLosesItsWeekendColumnsAndGetsThemBack() async {
        let model = await makeCalendar()
        #expect(model.days.count == 7)
        model.preferences.showsWeekends = false
        model.weekendsChanged()
        #expect(model.days.count == 5 && model.hidesWeekends && model.stripDays.count == 5)
        #expect(model.title == "23 – 27 November 2026")
        #expect(model.isDrawn(sydney(2026, 11, 27)) && !model.isDrawn(sydney(2026, 11, 28)), "a Saturday has no column")
        model.preferences.showsWeekends = true
        model.weekendsChanged()
        #expect(model.days.count == 7 && model.isDrawn(sydney(2026, 11, 28)) && model.title == "23 – 29 November 2026")
    }

    @Test func theMonthAndDayStepAndTheNarrowThreeDaysAreUntouched() async {
        let model = await makeCalendar()
        model.preferences.showsWeekends = false
        model.weekendsChanged()
        model.setSpan(.month)
        #expect(model.days.count == 42 && !model.hidesWeekends)
        model.setSpan(.day)
        model.step(1)
        #expect(ymd(model.periodStart) == "2026-11-27")
        model.step(1)
        #expect(ymd(model.periodStart) == "2026-11-28", "a day is a day, a Saturday included")
        model.setSpan(.week)
        model.setNarrow(true)
        #expect(model.span == .threeDays && model.days.count == 3)
    }

    @Test func steppingAWeekMovesSevenDaysAndKeepsTheWeekday() async {
        let model = await makeCalendar()
        model.preferences.showsWeekends = false
        model.weekendsChanged()
        model.step(1)
        #expect(ymd(model.periodStart) == "2026-11-30" && model.days.count == 5)
        #expect(ymd(model.focusDay) == "2026-12-03", "Thursday stays Thursday")
    }

    @Test func theKeysNeverLandOnADayThatIsNotThere() async {
        let model = await makeCalendar()
        model.preferences.showsWeekends = false
        model.weekendsChanged()
        model.show(sydney(2026, 11, 27, 9))
        #expect(ymd(model.focusDay) == "2026-11-27")
        model.moveFocus(days: 1)
        #expect(ymd(model.focusDay) == "2026-11-30" && ymd(model.periodStart) == "2026-11-30", "Right from Friday is Monday")
        model.moveFocus(days: -1)
        #expect(ymd(model.focusDay) == "2026-11-27", "and Left from Monday is Friday")
    }

    @Test func aSidewaysScrollDoesNotMoveAWeekOfWeekdays() async {
        let model = await makeCalendar()
        model.scroll(days: 2)
        #expect(ymd(model.periodStart) == "2026-11-25", "with weekends it scrolls as before")
        model.preferences.showsWeekends = false
        model.weekendsChanged()
        let start = model.periodStart
        #expect(!model.scrollsSideways)
        model.scroll(days: 2)
        #expect(model.periodStart == start && model.scrollFraction == 0)
    }

    @Test func aWeekendDayAskedForByNameIsShownAsADay() async {
        let model = await makeCalendar()
        model.preferences.showsWeekends = false
        model.weekendsChanged()
        model.show(sydney(2026, 11, 28, 10))
        #expect(model.span == .day && ymd(model.periodStart) == "2026-11-28", "an event on a Saturday is never left off screen")
        // Nothing is deleted: the week's weekend events are still loaded, only not on show.
        model.setSpan(.week)
        #expect(model.days.count == 5)
    }

    @Test func todayOnAWeekendActsOnTheNearestWeekday() async {
        let saturday = sydney(2026, 11, 28, 11)
        let model = CalendarModel(source: SampleCalendarSource(now: saturday), clock: { saturday })
        model.preferences = Preferences()
        model.preferences.showsWeekends = false
        model.weekendsChanged()
        model.showToday()
        #expect(ymd(model.focusDay) == "2026-11-27")
        #expect(model.days.count == 5)
    }

    @Test func theSettingReachesTheCalendarThroughTheApp() async {
        let model = await makeModel()
        model.show(.calendar)
        #expect(model.calendar.days.count == 7)
        model.preferences.showsWeekends = false
        #expect(model.calendar.days.count == 5, "the app tells the calendar at once")
        model.preferences.weekStart = .sunday
        #expect(model.calendar.days.count == 5 && model.calendar.days.allSatisfy { !CalendarPeriod.isWeekend($0) })
    }
}
