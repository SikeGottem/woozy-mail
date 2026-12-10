// Tests that a drag changes only an event's times, that an event running past midnight survives a resize and the form's End field, and that a drag which changes nothing writes nothing.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

/// Counts which kind of write each change used.
private final class CountingSource: CalendarSource, @unchecked Sendable {
    let inner = SampleCalendarSource(now: snapshotNow)
    private let lock = NSLock()
    private var _updates = 0, _retimes = 0
    var updates: Int { lock.withLock { _updates } }
    var retimes: Int { lock.withLock { _retimes } }
    func calendars() async throws -> [CalendarInfo] { try await inner.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] { try await inner.events(in: calendars, from: from, to: to) }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { try await inner.create(draft, in: calendar) }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent {
        lock.withLock { _updates += 1 }
        return try await inner.update(event, to: draft)
    }
    func retime(_ event: CalendarEvent, start: Date, end: Date) async throws -> CalendarEvent {
        lock.withLock { _retimes += 1 }
        return try await inner.update(event, to: CalendarModel.draft(of: { var moved = event; moved.start = start; moved.end = end; return moved }()))
    }
    func delete(_ event: CalendarEvent) async throws { try await inner.delete(event) }
}

private func sydney(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    LocalTime.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func event(_ start: Date, _ end: Date) -> CalendarEvent {
    CalendarEvent(id: "a/night", eventID: "night", calendarID: "a", accountEmail: "e@example.com", title: "Night shift", start: start, end: end, isAllDay: false)
}

@MainActor
@Suite struct CalendarSafeWrites {
    @Test func aDragAndItsUndoChangeOnlyTheTimes() async {
        let source = CountingSource()
        let model = CalendarModel(source: source, clock: { snapshotNow })
        var undo: (() -> Void)?
        model.toast = { _, _, _, run in if let run { undo = run } }
        await model.refresh()
        let cookout = model.events.first { $0.title == "Cookout" }!
        let moved = await model.move(cookout, start: cookout.start.addingTimeInterval(3600), end: cookout.end.addingTimeInterval(3600))
        #expect(moved)
        #expect(source.retimes == 1 && source.updates == 0, "the title, place and notes are never sent on a drag")
        undo?()
        for _ in 0..<400 where source.retimes < 2 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(source.retimes == 2 && source.updates == 0, "Undo puts the times back the same way")
        #expect(model.events.first { $0.id == cookout.id }?.start == cookout.start)
    }

    @Test func resizingAnEventThatRunsPastMidnightDoesNotCutItBack() {
        let days = (0..<7).map { LocalTime.calendar.date(byAdding: .day, value: $0, to: sydney(2026, 11, 23))! }
        let night = event(sydney(2026, 11, 22 + 1, 22), sydney(2026, 11, 24, 2))
        func resize(_ height: CGFloat) -> (Date, Date) {
            let p = CalendarModel.proposed(for: night, translation: CGSize(width: 0, height: height), columnWidth: 100, hourHeight: 60, days: days, kind: .resize)
            return (p.start, p.end)
        }
        #expect(resize(15) == (night.start, sydney(2026, 11, 24, 2, 15)), "a quarter hour longer, not cut to midnight")
        #expect(resize(-60) == (night.start, sydney(2026, 11, 24, 1)))
        #expect(resize(5000).1 == sydney(2026, 11, 25, 0), "it stops at the end of the day it already ends on")
        #expect(resize(2) == (night.start, night.end), "a twitch gives the event's own times back, so nothing is written")
    }

    @Test func aDragThatComesToNothingKeepsALateStartWhereItIs() {
        let days = (0..<7).map { LocalTime.calendar.date(byAdding: .day, value: $0, to: sydney(2026, 11, 23))! }
        let late = event(sydney(2026, 11, 24, 23, 50), sydney(2026, 11, 25, 0, 30))
        let p = CalendarModel.proposed(for: late, translation: CGSize(width: 3, height: 4), columnWidth: 100, hourHeight: 60, days: days, kind: .move)
        #expect(p.start == late.start && p.end == late.end, "11:50 pm is not pulled back to 11:45 by a 4-point drag")
    }

    @Test func theFormsEndFieldKeepsAnOvernightEvent() {
        let start = sydney(2026, 11, 24, 22)
        let nextTwo = sydney(2026, 11, 25, 2)
        // Looking at an event that already ends at 2 am the next day: the field reads "2:00 am" and must mean the same moment.
        #expect(CalendarModel.formEnd(hour: 2, minute: 0, start: start, current: nextTwo) == nextTwo)
        // Typing "1 am" after a 10 pm start is 1 am the next day, not ten fifteen.
        #expect(CalendarModel.formEnd(hour: 1, minute: 0, start: start, current: start.addingTimeInterval(3600)) == sydney(2026, 11, 25, 1))
        // An ordinary end is untouched.
        #expect(CalendarModel.formEnd(hour: 23, minute: 30, start: start, current: nextTwo) == sydney(2026, 11, 24, 23, 30))
        // A slip is not a 23-hour event: "9 am" after a 10 am start stays on the day, for the form to correct as it always did.
        let ten = sydney(2026, 11, 24, 10)
        #expect(CalendarModel.formEnd(hour: 9, minute: 0, start: ten, current: ten.addingTimeInterval(3600)) == sydney(2026, 11, 24, 9))
    }
}
