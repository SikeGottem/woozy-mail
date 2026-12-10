// Tests that a saved event shows at once while Google is still being written to: the form closes, Undo works before and after the write lands, and a failed write puts things back and reopens the form.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

/// The sample calendar with writes that wait until they are let through, and can be made to fail.
private final class GatedSource: CalendarSource, @unchecked Sendable {
    let inner = SampleCalendarSource(now: snapshotNow)
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var failing = false
    private(set) var deleted = 0

    struct Refused: LocalizedError { var errorDescription: String? { "Google said no." } }

    func failWrites() { lock.withLock { failing = true } }
    func letThrough() {
        let all = lock.withLock { let all = waiting; waiting = []; return all }
        all.forEach { $0.resume() }
    }
    var isWaiting: Bool { lock.withLock { !waiting.isEmpty } }

    private func gate() async throws {
        await withCheckedContinuation { continuation in lock.withLock { waiting.append(continuation) } }
        if lock.withLock({ failing }) { throw Refused() }
    }

    func calendars() async throws -> [CalendarInfo] { try await inner.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] { try await inner.events(in: calendars, from: from, to: to) }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent {
        try await gate()
        return try await inner.create(draft, in: calendar)
    }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent {
        try await gate()
        return try await inner.update(event, to: draft)
    }
    func delete(_ event: CalendarEvent) async throws {
        lock.withLock { deleted += 1 }
        try await inner.delete(event)
    }
}

@MainActor
private func make() async -> (CalendarModel, GatedSource, () -> [String]) {
    let source = GatedSource()
    let model = CalendarModel(source: source, clock: { snapshotNow })
    final class Notes { var said: [String] = []; var undo: (() -> Void)? }
    let notes = Notes()
    model.toast = { text, _, _, run in notes.said.append(text); if run != nil { notes.undo = run } }
    undoBox = { notes.undo?() }
    await model.refresh()
    return (model, source, { notes.said })
}

@MainActor private var undoBox: () -> Void = {}

@MainActor
private func waitUntil(_ done: @MainActor () -> Bool) async {
    for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
}

@MainActor
@Suite(.serialized) struct CalendarInstantSaveTests {
    @Test func aNewEventShowsBeforeGoogleAnswers() async {
        let (model, source, said) = await make()
        let before = model.events.count
        model.openNew()
        model.form?.title = "Coffee with Kofi"
        let saving = Task { await model.save() }
        await waitUntil { source.isWaiting }
        #expect(model.form == nil, "the form closes straight away")
        #expect(model.events.count == before + 1, "the event is on the grid before the write lands")
        let shown = model.events.first { $0.title == "Coffee with Kofi" }
        #expect(shown != nil)
        #expect(model.selected == nil, "a new event is drawn, not opened")
        #expect(shown.map(model.isBeingMade) == true)
        #expect(shown.map(model.canChange) == false, "it cannot be changed until Google has it")
        #expect(said().contains("Added to Personal"))
        #expect(model.hasPending)
        source.letThrough()
        await saving.value
        let made = model.events.filter { $0.title == "Coffee with Kofi" }
        #expect(made.count == 1, "the stand-in is swapped for the real event, not doubled")
        #expect(made.first.map(model.isBeingMade) == false)
        #expect(made.first.map(model.canChange) == true)
        #expect(model.selected == nil, "Google's answer opens nothing either")
        #expect(!model.hasPending)
    }

    @Test func aFetchWhileItIsBeingWrittenKeepsItDrawn() async {
        let (model, source, _) = await make()
        model.openNew()
        model.form?.title = "Print proofs"
        let saving = Task { await model.save() }
        await waitUntil { source.isWaiting }
        await model.refresh()
        #expect(model.events.contains { $0.title == "Print proofs" })
        source.letThrough()
        await saving.value
        #expect(model.events.filter { $0.title == "Print proofs" }.count == 1)
    }

    @Test func undoBeforeTheWriteLandsLeavesNothingBehind() async {
        let (model, source, _) = await make()
        model.openNew()
        model.form?.title = "Never mind"
        let saving = Task { await model.save() }
        await waitUntil { source.isWaiting }
        undoBox()
        #expect(!model.events.contains { $0.title == "Never mind" }, "gone from the grid at once")
        source.letThrough()
        await saving.value
        #expect(!model.events.contains { $0.title == "Never mind" })
        #expect(source.deleted == 1, "what Google made in the meantime is taken out again")
        await model.refresh()
        #expect(!model.events.contains { $0.title == "Never mind" })
    }

    @Test func undoAfterTheWriteDeletesTheRealEvent() async {
        let (model, source, _) = await make()
        model.openNew()
        model.form?.title = "Second thoughts"
        let saving = Task { await model.save() }
        await waitUntil { source.isWaiting }
        source.letThrough()
        await saving.value
        undoBox()
        await waitUntil { source.deleted == 1 }
        #expect(source.deleted == 1)
        #expect(!model.events.contains { $0.title == "Second thoughts" })
    }

    @Test func aFailedWriteTakesTheEventOffAndReopensTheForm() async {
        let (model, source, _) = await make()
        let before = model.events.count
        source.failWrites()
        model.openNew()
        model.form?.title = "Will not save"
        model.form?.notes = "kept"
        let saving = Task { await model.save() }
        await waitUntil { source.isWaiting }
        #expect(model.form == nil)
        source.letThrough()
        await saving.value
        #expect(model.events.count == before)
        #expect(model.selected == nil)
        #expect(model.form?.title == "Will not save", "what was typed comes back")
        #expect(model.form?.notes == "kept")
        #expect(model.form?.error == "Google said no.")
    }

    @Test func aChangeShowsAtOnceAndGoesBackIfItFails() async {
        let (model, source, _) = await make()
        let old = model.events.first { $0.title == "Cookout" }!
        model.openEdit(old)
        model.form?.title = "Cookout at ours"
        let saving = Task { await model.save() }
        await waitUntil { source.isWaiting }
        #expect(model.form == nil)
        #expect(model.events.contains { $0.id == old.id && $0.title == "Cookout at ours" }, "the new title is drawn before the write lands")
        source.failWrites()
        source.letThrough()
        await saving.value
        #expect(model.events.contains { $0.id == old.id && $0.title == "Cookout" }, "a refused change goes back")
        #expect(model.form?.title == "Cookout at ours")
        #expect(model.form?.error == "Google said no.")
    }

    @Test func anEventMadeOnAScrolledWeekDoesNotJumpTheWeekBack() async {
        let (model, source, _) = await make()
        model.scroll(days: 2.5)
        let start = model.periodStart
        model.openNew(at: LocalTime.calendar.date(byAdding: .hour, value: 10, to: LocalTime.calendar.date(byAdding: .day, value: 1, to: start)!)!)
        model.form?.title = "Stay put"
        let saving = Task { await model.save() }
        await waitUntil { source.isWaiting }
        #expect(model.periodStart == start)
        #expect(abs(model.scrollFraction - 0.5) < 0.0001)
        source.letThrough()
        await saving.value
    }
}
