// Tests that an event deleted here stays off the grid when a fetch that was already on its way still holds it, and that a failure's note does not say "Couldn't" twice.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

/// The sample calendar, except that fetches go on returning an event after it was deleted, as a late fetch can.
private final class StaleSource: CalendarSource, @unchecked Sendable {
    let inner = SampleCalendarSource(now: snapshotNow)
    private let lock = NSLock()
    private var kept: [CalendarEvent] = []

    func calendars() async throws -> [CalendarInfo] { try await inner.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        try await inner.events(in: calendars, from: from, to: to) + lock.withLock { kept }
    }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { try await inner.create(draft, in: calendar) }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { try await inner.update(event, to: draft) }
    func delete(_ event: CalendarEvent) async throws {
        try await inner.delete(event)
        lock.withLock { kept.append(event) }
    }
}

private final class Clock: @unchecked Sendable {
    var now = snapshotNow
}

@MainActor
@Suite struct CalendarGone {
    @Test func aDeletedEventDoesNotComeBackWithALateFetch() async {
        let clock = Clock()
        let model = CalendarModel(source: StaleSource(), clock: { clock.now })
        model.deleteGrace = .zero
        await model.refresh()
        let cookout = model.events.first { $0.title == "Cookout" }!
        model.delete(cookout)
        for _ in 0..<100 where model.events.contains(where: { $0.id == cookout.id }) { try? await Task.sleep(for: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(30))
        await model.refresh()
        #expect(!model.events.contains { $0.id == cookout.id }, "a fetch that still holds it does not put it back")
        // Long after, what Google says is believed again.
        clock.now = snapshotNow.addingTimeInterval(CalendarModel.goneFor + 5)
        await model.refresh()
        #expect(model.events.contains { $0.id == cookout.id })
    }

    @Test func aFailureIsSaidOnce() {
        #expect(CalendarModel.failure("Couldn't delete it", MailError("Couldn't delete the event: Google said no.")) == "Couldn't delete the event: Google said no.")
        #expect(CalendarModel.failure("Couldn't delete it", MailError("The network is down.")) == "Couldn't delete it: The network is down.")
    }
}
