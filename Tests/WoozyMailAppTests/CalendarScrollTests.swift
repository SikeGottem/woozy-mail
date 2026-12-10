// Tests the calendar's sideways scroll: the days move by any amount and stay where they are left, a gesture is held to the way it began, and jumps line the week up again.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

@MainActor
private func makeCalendar() async -> CalendarModel {
    let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    await model.refresh()
    return model
}

@MainActor
@Suite struct CalendarScrollTests {
    @Test func aScrollMovesByPartOfADayAndStaysThere() async {
        let model = await makeCalendar()
        // The sample week starts on Monday 23 November 2026.
        model.scroll(days: 0.4)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-23")
        #expect(abs(model.scrollFraction - 0.4) < 0.0001, "it stops where it was left, not at a week or a day")
        #expect(!model.isAligned)
        #expect(model.stripDays.count == 8, "the day coming in from the trailing edge has a column")
        model.scroll(days: 0.9)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-24", "past a whole day, the first day moves on by one, not by a week")
        #expect(abs(model.scrollFraction - 0.3) < 0.0001)
        #expect(model.title == "24 – 30 November 2026")
    }

    @Test func scrollingBackCrossesDaysTheOtherWay() async {
        let model = await makeCalendar()
        model.scroll(days: -0.25)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-22")
        #expect(abs(model.scrollFraction - 0.75) < 0.0001)
        model.scroll(days: -2)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-20")
        #expect(model.days.count == 7)
    }

    @Test func aWeekLeftOffItsMondayIsNotAlignedAndTodayLinesItUp() async {
        let model = await makeCalendar()
        model.scroll(days: 2)
        #expect(model.scrollFraction == 0)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-25")
        #expect(!model.isAligned, "a week starting on a Wednesday is not where Today would put it")
        #expect(model.showsToday)
        model.showToday()
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-23")
        #expect(model.isAligned)
        #expect(model.scrollFraction == 0)
    }

    @Test func aStepAfterAScrollMovesAWeekFromWhereItWasLeft() async {
        let model = await makeCalendar()
        model.scroll(days: 1.5)
        let serial = model.jumpSerial
        model.step(1)
        #expect(LocalTime.dayString(model.periodStart) == "2026-12-01")
        #expect(model.scrollFraction == 0, "a jump leaves no part-day behind")
        #expect(model.jumpSerial == serial + 1, "a jump slides the days in; a scroll does not")
    }

    @Test func aScrollDoesNotCountAsAJump() async {
        let model = await makeCalendar()
        let serial = model.jumpSerial
        model.scroll(days: 3.2)
        #expect(model.jumpSerial == serial)
    }

    @Test func theFocusedDayStaysOnTheSheet() async {
        let model = await makeCalendar()
        // Today, Thursday 26, has the focus.
        #expect(LocalTime.dayString(model.focusDay) == "2026-11-26")
        model.scroll(days: 5)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-28")
        #expect(LocalTime.dayString(model.focusDay) == "2026-11-28", "scrolled off the leading edge, the focus moves to the first day on show")
        model.scroll(days: -10)
        #expect(LocalTime.dayString(model.focusDay) == "2026-11-24", "scrolled off the trailing edge, it moves to the last")
    }

    @Test func aScrollClosesTheOpenEventAndLeavesMonthAlone() async {
        let model = await makeCalendar()
        model.selected = model.events.first
        model.scroll(days: 0.1)
        #expect(model.selected == nil)
        model.setSpan(.month)
        let start = model.periodStart
        model.scroll(days: 3)
        #expect(model.periodStart == start)
        #expect(model.scrollFraction == 0)
        #expect(model.stripDays.count == 42)
    }

    @Test func dayViewScrollsADayAtATimeToo() async {
        let model = await makeCalendar()
        model.setSpan(.day)
        model.scroll(days: 1.5)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-27")
        #expect(abs(model.scrollFraction - 0.5) < 0.0001)
        #expect(model.stripDays.count == 2)
    }

    @Test func thePartShownDayCanTakeTheFocusWithoutMovingTheWeek() async {
        let model = await makeCalendar()
        model.scroll(days: 0.5)
        let next = LocalTime.calendar.date(byAdding: .day, value: 7, to: model.periodStart)!
        model.focus(next)
        #expect(LocalTime.dayString(model.periodStart) == "2026-11-23", "a click on the day coming in does not jump to its week")
        #expect(model.focusDay == next)
        #expect(abs(model.scrollFraction - 0.5) < 0.0001)
    }

    @Test func scrollingFarLoadsTheDaysItReaches() async {
        let model = await makeCalendar()
        let before = model.loadedRange
        for _ in 0..<70 { model.scroll(days: 1) }
        // The fetch runs on its own; give it a moment.
        for _ in 0..<50 where !model.periodIsLoaded { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.periodIsLoaded)
        #expect(model.loadedRange?.to != before?.to)
    }
}

@Suite struct ScrollLockTests {
    @Test func aSidewaysGestureMovesTheDaysByWhatTheFingersMoved() {
        var lock = ScrollLock()
        #expect(lock.feed(dx: 0, dy: 0, phase: .began, momentum: false) == nil)
        #expect(lock.feed(dx: -2, dy: 0.5, phase: .changed, momentum: false) == nil, "too little to call yet: it passes through")
        #expect(lock.feed(dx: -4, dy: 0.5, phase: .changed, momentum: false) == -6, "once called sideways, what was held back is given too")
        #expect(lock.feed(dx: -10, dy: 6, phase: .changed, momentum: false) == -10)
        #expect(lock.feed(dx: 1, dy: -20, phase: .changed, momentum: false) == 1, "it stays sideways even if the fingers drift up")
        #expect(lock.feed(dx: 0, dy: 0, phase: .ended, momentum: false) == nil, "the end always reaches the scroll view")
        #expect(lock.feed(dx: -8, dy: 0, phase: .none, momentum: true) == -8, "the glide after the fingers lift keeps moving the days")
    }

    @Test func anUpAndDownGestureIsLeftToTheHours() {
        var lock = ScrollLock()
        _ = lock.feed(dx: 0, dy: 0, phase: .began, momentum: false)
        #expect(lock.feed(dx: 0.5, dy: -5, phase: .changed, momentum: false) == nil)
        #expect(lock.axis == .upDown)
        #expect(lock.feed(dx: -30, dy: -1, phase: .changed, momentum: false) == nil, "a sideways drift in an up-and-down scroll does not move the days")
        #expect(lock.feed(dx: -9, dy: -9, phase: .none, momentum: true) == nil)
    }

    @Test func eachGestureIsCalledAfresh() {
        var lock = ScrollLock()
        _ = lock.feed(dx: 0, dy: 0, phase: .began, momentum: false)
        _ = lock.feed(dx: 0, dy: -9, phase: .changed, momentum: false)
        #expect(lock.axis == .upDown)
        _ = lock.feed(dx: 0, dy: 0, phase: .began, momentum: false)
        #expect(lock.feed(dx: 9, dy: 0, phase: .changed, momentum: false) == 9)
        #expect(lock.axis == .sideways)
    }

    @Test func aMouseWheelMovesTheDaysANotchAtATime() {
        var lock = ScrollLock()
        #expect(lock.feed(dx: -1, dy: 0, phase: .none, momentum: false, precise: false) == -12)
        #expect(lock.feed(dx: 0, dy: -1, phase: .none, momentum: false, precise: false) == nil, "an up-and-down notch scrolls the hours")
        #expect(lock.feed(dx: 2, dy: 0, phase: .none, momentum: false, precise: false) == 24)
    }
}
