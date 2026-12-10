// Tests the date card's month maths: Monday-first weeks of Sydney days, outside days marked, six rows always, and paging across a year.
import Foundation
import Testing
import WoozyMailCore

@Test func decemberTwentyTwentySixStartsOnATuesdayUnderMondayFirst() throws {
    let weeks = MonthGrid.weeks(containing: LocalTime.date(fromDay: "2026-12-10")!)
    #expect(weeks.count == 6 && weeks.allSatisfy { $0.count == 7 })
    #expect(weeks[0][0] == MonthDay(day: "2026-11-30", number: 30, inMonth: false))
    #expect(weeks[0][1] == MonthDay(day: "2026-12-01", number: 1, inMonth: true))
    #expect(weeks[1][3].day == "2026-12-10", "Thursday 10 December sits in the Thursday column")
    #expect(weeks[4][3] == MonthDay(day: "2026-12-31", number: 31, inMonth: true))
    #expect(weeks[4][4] == MonthDay(day: "2027-01-01", number: 1, inMonth: false))
    #expect(weeks[5].last?.day == "2027-01-10")
}

@Test func aMonthStartingOnMondayHasNoLeadingDaysAndEveryDayAppearsOnce() {
    // Monday 1 June 2026.
    let weeks = MonthGrid.weeks(containing: LocalTime.date(fromDay: "2026-06-17")!)
    #expect(weeks[0][0] == MonthDay(day: "2026-06-01", number: 1, inMonth: true))
    let inMonth = weeks.flatMap { $0 }.filter(\.inMonth)
    #expect(inMonth.map(\.number) == Array(1...30))
    #expect(Set(weeks.flatMap { $0 }.map(\.day)).count == 42)
}

@Test func aMonthEndingOnSundayAndLeapDaysAreRight() {
    let february = MonthGrid.weeks(containing: LocalTime.date(fromDay: "2028-02-10")!)
    #expect(february.flatMap { $0 }.filter(\.inMonth).count == 29, "2028 is a leap year")
    // May 2026 ends on Sunday the 31st: the last day of the month closes its week.
    let may = MonthGrid.weeks(containing: LocalTime.date(fromDay: "2026-05-05")!)
    #expect(may[4][6] == MonthDay(day: "2026-05-31", number: 31, inMonth: true))
    #expect(may[5][0] == MonthDay(day: "2026-06-01", number: 1, inMonth: false))
}

@Test func pagingCrossesTheYearAndLandsOnTheFirst() {
    let december = LocalTime.date(fromDay: "2026-12-10")!
    #expect(LocalTime.dayString(MonthGrid.month(1, from: december)) == "2027-01-01")
    #expect(LocalTime.dayString(MonthGrid.month(-12, from: december)) == "2025-12-01")
    #expect(LocalTime.dayString(MonthGrid.firstOfMonth(december)) == "2026-12-01")
}
