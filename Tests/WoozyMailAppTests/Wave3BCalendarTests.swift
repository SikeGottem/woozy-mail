// Tests Wave 3B calendar fixes: batch Lanes.slots parity, timezone re-anchoring and alert rescheduling, launch alert reconciliation, rolling 48h upcoming cache, write lifecycle concurrency, out-of-window invites, and account removal cleanup.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

private func sydneyAt(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    let monday = CalendarModel.monday(of: snapshotNow)
    let date = LocalTime.calendar.date(byAdding: .day, value: dayOffset, to: monday)!
    return LocalTime.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!
}

private func makeEvent(_ id: String, title: String? = nil, start: Date, end: Date, calendarID: String = "personal",
                       allDay: Bool = false, response: String? = nil) -> CalendarEvent {
    CalendarEvent(id: "\(calendarID)/\(id)", eventID: id, calendarID: calendarID, accountEmail: "me@example.com",
                  title: title ?? id, start: start, end: end, isAllDay: allDay, myResponse: response)
}

@MainActor
private func waitUntil(_ done: @MainActor () -> Bool) async {
    for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
}

/// A calendar source whose create, delete, respond, and series updates can be gated deterministically for concurrency tests.
private final class GatedWriteSource: CalendarSource, @unchecked Sendable {
    let inner = SampleCalendarSource(now: snapshotNow)
    private let lock = NSLock()
    private var gateCreate = false
    private var gateDelete = false
    private var gateRespond = false
    private var gateSeriesUpdate = false
    private var createContinuations: [CheckedContinuation<Void, Never>] = []
    private var deleteContinuations: [CheckedContinuation<Void, Never>] = []
    private var respondContinuations: [CheckedContinuation<Void, Never>] = []
    private var seriesContinuations: [CheckedContinuation<Void, Never>] = []
    private var _createdTitles: [String] = []
    private var _respondedAnswers: [InviteAnswer] = []

    var createdTitles: [String] { lock.withLock { _createdTitles } }
    var respondedAnswers: [InviteAnswer] { lock.withLock { _respondedAnswers } }
    var createWaitingCount: Int { lock.withLock { createContinuations.count } }
    var deleteWaitingCount: Int { lock.withLock { deleteContinuations.count } }
    var respondWaitingCount: Int { lock.withLock { respondContinuations.count } }
    var seriesWaitingCount: Int { lock.withLock { seriesContinuations.count } }

    func setGateCreate(_ on: Bool) { lock.withLock { gateCreate = on } }
    func setGateDelete(_ on: Bool) { lock.withLock { gateDelete = on } }
    func setGateRespond(_ on: Bool) { lock.withLock { gateRespond = on } }
    func setGateSeriesUpdate(_ on: Bool) { lock.withLock { gateSeriesUpdate = on } }

    func releaseCreates() {
        let waiting = lock.withLock { let w = createContinuations; createContinuations = []; return w }
        waiting.forEach { $0.resume() }
    }
    func releaseDeletes() {
        let waiting = lock.withLock { let w = deleteContinuations; deleteContinuations = []; return w }
        waiting.forEach { $0.resume() }
    }
    func releaseResponds() {
        let waiting = lock.withLock { let w = respondContinuations; respondContinuations = []; return w }
        waiting.forEach { $0.resume() }
    }
    func releaseSeriesUpdates() {
        let waiting = lock.withLock { let w = seriesContinuations; seriesContinuations = []; return w }
        waiting.forEach { $0.resume() }
    }

    func calendars() async throws -> [CalendarInfo] { try await inner.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        try await inner.events(in: calendars, from: from, to: to)
    }
    func scopes(for event: CalendarEvent) -> [SeriesScope] { inner.scopes(for: event) }

    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent {
        if lock.withLock({ gateCreate }) {
            await withCheckedContinuation { cont in lock.withLock { createContinuations.append(cont) } }
        }
        lock.withLock { _createdTitles.append(draft.title) }
        return try await inner.create(draft, in: calendar)
    }

    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent {
        try await inner.update(event, to: draft)
    }

    func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent {
        if lock.withLock({ gateSeriesUpdate }) {
            await withCheckedContinuation { cont in lock.withLock { seriesContinuations.append(cont) } }
        }
        return try await inner.update(event, to: draft, scope: scope)
    }

    func delete(_ event: CalendarEvent) async throws {
        if lock.withLock({ gateDelete }) {
            await withCheckedContinuation { cont in lock.withLock { deleteContinuations.append(cont) } }
        }
        try await inner.delete(event)
    }

    func delete(_ event: CalendarEvent, scope: SeriesScope) async throws {
        if lock.withLock({ gateDelete }) {
            await withCheckedContinuation { cont in lock.withLock { deleteContinuations.append(cont) } }
        }
        try await inner.delete(event, scope: scope)
    }

    func respond(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool) async throws {
        if lock.withLock({ gateRespond }) {
            await withCheckedContinuation { cont in lock.withLock { respondContinuations.append(cont) } }
        }
        lock.withLock { _respondedAnswers.append(answer) }
        try await inner.respond(event, answer: answer, wholeSeries: wholeSeries)
    }
}

@Suite(.serialized) @MainActor struct Wave3BCalendarTests {
    // MARK: CAL-07: Lanes.slots batch parity with Lanes.slot

    @Test func batchLanesSlotsMatchesSingleLanesSlotAcrossAllOverlapPatterns() {
        let day = sydneyAt(0, 0)
        let dayEnd = day.addingTimeInterval(86_400)
        let events: [CalendarEvent] = [
            // Run 1: 3-event cascade with reused column 0
            makeEvent("c1", start: sydneyAt(0, 8, 0), end: sydneyAt(0, 9, 0)),
            makeEvent("c2", start: sydneyAt(0, 8, 45), end: sydneyAt(0, 11, 0)),
            makeEvent("c3", start: sydneyAt(0, 9, 30), end: sydneyAt(0, 10, 30)),
            makeEvent("c4", start: sydneyAt(0, 10, 15), end: sydneyAt(0, 11, 30)),
            // Run 2: isolated single event
            makeEvent("solo", start: sydneyAt(0, 12, 0), end: sydneyAt(0, 12, 30)),
            // Run 3: close-start side-by-side run (10 min apart -> no cascade)
            makeEvent("s1", start: sydneyAt(0, 13, 0), end: sydneyAt(0, 16, 0)),
            makeEvent("s2", start: sydneyAt(0, 13, 10), end: sydneyAt(0, 14, 0)),
            makeEvent("s3", start: sydneyAt(0, 15, 0), end: sydneyAt(0, 16, 0)),
            // Run 4: deep 5-event cascade hitting deepest clamp
            makeEvent("d1", start: sydneyAt(0, 17, 0), end: sydneyAt(0, 21, 0)),
            makeEvent("d2", start: sydneyAt(0, 17, 30), end: sydneyAt(0, 21, 0)),
            makeEvent("d3", start: sydneyAt(0, 18, 0), end: sydneyAt(0, 21, 0)),
            makeEvent("d4", start: sydneyAt(0, 18, 30), end: sydneyAt(0, 21, 0)),
            makeEvent("d5", start: sydneyAt(0, 19, 0), end: sydneyAt(0, 21, 0)),
        ]
        let placed = CalendarModel.place(events, from: day, to: dayEnd)

        for width in [CGFloat(80), CGFloat(113), CGFloat(160), CGFloat(320)] {
            for inset in [CGFloat(0), CGFloat(2)] {
                let batch = Lanes.slots(for: placed, in: width, inset: inset)
                #expect(batch.count == placed.count)
                for item in placed {
                    let single = Lanes.slot(item, among: placed, in: width, inset: inset)
                    #expect(batch[item.id] == single, "mismatch for \(item.id) at width \(width) inset \(inset)")
                }
            }
        }
    }

    // MARK: CAL-03: CalendarModel.timeZoneChanged() re-anchoring and alert rescheduling

    @Test func timeZoneChangedReanchorsMidnightAlignmentAndReschedulesAlerts() async {
        let newYork = TimeZone(identifier: "America/New_York")!
        let source = SampleCalendarSource(now: snapshotNow)
        let calendar = CalendarModel(source: source, clock: { snapshotNow })
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), calendar: calendar, clock: { snapshotNow })
        await calendar.refresh()
        let fake = FakeNotifier()
        model.alerts.notifier = fake
        model.rescheduleAlerts()
        let scheduledBefore = fake.scheduled.count
        #expect(scheduledBefore > 0)
        #expect(calendar.isAligned)

        // Perform the timezone switch synchronously on @MainActor so LocalTime.pinned never leaks across parallel suites.
        let refreshTask: Task<Void, Never> = {
            LocalTime.pinned = newYork
            defer { LocalTime.pinned = nil }

            // Before timeZoneChanged(), periodStart is still Sydney midnight (not NY midnight).
            #expect(LocalTime.calendar.startOfDay(for: calendar.periodStart) != calendar.periodStart)

            let task = calendar.timeZoneChanged()
            #expect(LocalTime.calendar.startOfDay(for: calendar.periodStart) == calendar.periodStart, "periodStart snapped to NY midnight")
            #expect(LocalTime.calendar.startOfDay(for: calendar.focusDay) == calendar.focusDay, "focusDay snapped to NY midnight")
            #expect(calendar.isAligned, "week alignment restored in the new timezone")
            #expect(calendar.loadedRange == nil, "loaded range cleared for fresh timezone fetch")
            #expect(calendar.showsToday)

            // Rescheduling alerts right after timezone change re-registers triggers for the new timezone identifier.
            model.rescheduleAlerts()
            #expect(fake.scheduled.count > scheduledBefore, "existing alerts re-scheduled with new timezone components")
            #expect(fake.scheduled.last?.timeZoneIdentifier == newYork.identifier)
            return task
        }()
        refreshTask.cancel()
    }

    // MARK: CAL-06: UpcomingAlerts launch reconciliation & rolling 48h cache

    @Test func launchReconciliationRemovesOrphanedEventAndTaskNotificationsOncePerDomain() async {
        let fake = FakeNotifier()
        fake.pendingSystemIDs = ["event:personal/orphan", "event:personal/kept", "task:99", "task:7", "mail:leave-alone"]
        let alerts = UpcomingAlerts()
        alerts.notifier = fake

        await alerts.reconcileFromSystem()

        let keptEvent = makeEvent("kept", title: "Kept", start: snapshotNow.addingTimeInterval(7200), end: snapshotNow.addingTimeInterval(10_800))
        let keptTask = TodoItem(id: 7, title: "Still due", dueDate: LocalTime.dayString(snapshotNow), dueTime: "17:00")

        // First pass: events loaded, tasks not yet loaded -> only orphaned event alert removed.
        alerts.update(events: [keptEvent], tasks: nil, quiet: nil, now: snapshotNow)
        #expect(fake.removed == ["event:personal/orphan"])
        #expect(!fake.removed.contains("task:99"), "tasks not loaded yet: do not remove task alerts prematurely")
        #expect(!fake.removed.contains("mail:leave-alone"))

        // Second pass: tasks loaded -> orphaned task alert removed; kept alerts untouched.
        alerts.update(events: [keptEvent], tasks: [keptTask], quiet: nil, now: snapshotNow)
        #expect(fake.removed.sorted() == ["event:personal/orphan", "task:99"])
    }

    @Test func rollingUpcomingCachePreservesNext48HoursWhileViewingDistantMonth() async {
        let source = SampleCalendarSource(now: snapshotNow)
        let calendar = CalendarModel(source: source, clock: { snapshotNow })
        await calendar.refresh()
        let nearUpcoming = calendar.upcomingVisible(now: snapshotNow)
        #expect(nearUpcoming != nil && !(nearUpcoming?.isEmpty ?? true))

        // Navigate far into the future so loadedRange no longer covers today.
        calendar.step(weeks: 30)
        await waitUntil { calendar.periodIsLoaded && calendar.status == .idle }
        #expect(calendar.loadedRange.map { $0.from > snapshotNow } == true)

        let whileFar = calendar.upcomingVisible(now: snapshotNow)
        #expect(whileFar != nil && !(whileFar?.isEmpty ?? true), "48h upcoming cache stays available while browsing distant months")
    }

    // MARK: CAL-09: Write lifecycle (saving release, writesInFlight for deletes & RSVPs, series holds)

    @Test func savingReleasesBeforeFirstWriteFinishesSoSecondFormSaves() async {
        let source = GatedWriteSource()
        let calendar = CalendarModel(source: source, clock: { snapshotNow })
        await calendar.refresh()
        source.setGateCreate(true)

        calendar.openNew(at: sydneyAt(4, 9))
        calendar.form?.title = "First event"
        let first = Task { await calendar.save() }
        await waitUntil { source.createWaitingCount == 1 }
        #expect(calendar.form == nil)
        #expect(calendar.writesInFlight == 1)

        // While the first create is still in flight, open and save a second form.
        calendar.openNew(at: sydneyAt(4, 11))
        calendar.form?.title = "Second event"
        let second = Task { await calendar.save() }
        await waitUntil { source.createWaitingCount == 2 }
        #expect(calendar.form == nil, "second form was not silently dropped")
        #expect(calendar.writesInFlight == 2)

        source.releaseCreates()
        await first.value
        await second.value
        #expect(calendar.writesInFlight == 0)
        #expect(Set(source.createdTitles) == ["First event", "Second event"])
    }

    @Test func writesInFlightTracksDeleteAndRSVPAndOutOfWindowInviteDoesNotLeakIntoEvents() async {
        let source = GatedWriteSource()
        let calendar = CalendarModel(source: source, clock: { snapshotNow })
        calendar.deleteGrace = .zero
        await calendar.refresh()

        // 1) Track writesInFlight around source.delete
        source.setGateDelete(true)
        let cookout = calendar.events.first { $0.title == "Cookout" }!
        calendar.delete(cookout)
        await waitUntil { source.deleteWaitingCount == 1 }
        #expect(calendar.writesInFlight == 1 && calendar.hasPending, "delete in flight keeps hasPending true for quit flush")
        source.releaseDeletes()
        await waitUntil { calendar.writesInFlight == 0 }
        #expect(!calendar.hasPending)

        // 2) Track writesInFlight around source.respond AND verify out-of-window invite never appends to calendar.events
        source.setGateRespond(true)
        let farStart = LocalTime.calendar.date(byAdding: .day, value: 250, to: snapshotNow)!
        let farInvite = makeEvent("far-invite", title: "Far summit", start: farStart, end: farStart.addingTimeInterval(3600), response: "needsAction")
        var observedAnswer: InviteAnswer?
        var undoAction: (() -> Void)?
        calendar.toast = { _, _, _, run in if let run { undoAction = run } }

        let beforeCount = calendar.events.count
        let responding = Task {
            await calendar.answer(farInvite, with: .accepted, wholeSeries: false) { observedAnswer = $0 }
        }
        await waitUntil { source.respondWaitingCount == 1 }
        #expect(calendar.writesInFlight == 1 && calendar.hasPending, "RSVP in flight keeps hasPending true for quit flush")
        #expect(observedAnswer == .accepted)
        #expect(!calendar.events.contains { $0.id == farInvite.id }, "out-of-window invite must not leak into calendar.events")
        #expect(calendar.events.count == beforeCount)

        source.releaseResponds()
        #expect(await responding.value)
        #expect(calendar.writesInFlight == 0)

        // Undo reverts the out-of-window invite callback without polluting calendar.events.
        source.setGateRespond(false)
        undoAction?()
        await waitUntil { observedAnswer == .needsAction }
        #expect(observedAnswer == .needsAction)
        #expect(!calendar.events.contains { $0.id == farInvite.id })
    }

    @Test func seriesChangeHoldsModifiedOccurrencesAcrossConcurrentRefresh() async {
        let source = GatedWriteSource()
        let calendar = CalendarModel(source: source, clock: { snapshotNow })
        await calendar.refresh()
        source.setGateSeriesUpdate(true)

        let wedGym = calendar.events.first { $0.title == "Gym" && $0.start == sydneyAt(2, 7) }!
        calendar.open(wedGym)
        calendar.form?.title = "Morning run"
        await calendar.save()
        let updating = Task { await calendar.answer(.all) }
        await waitUntil { source.seriesWaitingCount == 1 }

        // A concurrent refresh while the series write is in flight must not snap occurrences back to "Gym".
        await calendar.refresh()
        #expect(calendar.events.filter { $0.title == "Morning run" }.count == 9)
        #expect(calendar.events.filter { $0.title == "Gym" }.isEmpty)

        source.releaseSeriesUpdates()
        await updating.value
        #expect(calendar.events.filter { $0.title == "Morning run" }.count == 9)
    }

    // MARK: CAL-10 & CAL-02: Source coalescing, account removal cleanup, and drag isolation properties

    @Test func accountsChangedClearsStateWhenLastAccountIsRemovedAndCoalescesDiscovery() async {
        let lock = NSLock()
        var makeCalls = 0
        var allowSource = true
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wave3b-cal-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }

        let calendar = CalendarModel(
            source: nil,
            sourceMaker: {
                lock.withLock { makeCalls += 1 }
                try? await Task.sleep(for: .milliseconds(30))
                return lock.withLock { allowSource } ? SampleCalendarSource(now: snapshotNow) : nil
            },
            cache: CalendarCacheFile(url: file),
            clock: { snapshotNow }
        )

        // Concurrent resolveSource calls share a single sourceMaker() invocation.
        async let s1 = calendar.resolveSource()
        async let s2 = calendar.resolveSource()
        let (r1, r2) = await (s1, s2)
        #expect(r1 != nil && r2 != nil)
        #expect(lock.withLock { makeCalls } == 1, "concurrent discovery coalesced into one call")

        await calendar.refresh()
        await calendar.flushPending()
        #expect(!calendar.events.isEmpty && !calendar.calendars.isEmpty)

        // Dragging updates movingEventID and isDragging only on start/end.
        let cookout = calendar.events.first { $0.title == "Cookout" }!
        #expect(calendar.movingEventID == nil && !calendar.isDragging)
        calendar.moveChanged(cookout, translation: CGSize(width: 0, height: 50), columnWidth: 100, hourHeight: 50, kind: .move)
        #expect(calendar.movingEventID == cookout.id && calendar.isDragging)
        _ = calendar.escape()
        #expect(calendar.movingEventID == nil && !calendar.isDragging)

        // Removing the last Google account clears in-memory state and clears the cache file.
        lock.withLock { allowSource = false }
        await calendar.accountsChanged()
        await calendar.flushPending()
        #expect(calendar.calendars.isEmpty)
        #expect(calendar.events.isEmpty)
        #expect(calendar.loadedRange == nil)
        #expect(calendar.selected == nil && calendar.form == nil)

        // Re-launching from the cleared cache loads no stale events from the removed account.
        let relaunched = CalendarModel(source: nil, sourceMaker: { nil }, cache: CalendarCacheFile(url: file), clock: { snapshotNow })
        relaunched.start()
        #expect(relaunched.calendars.isEmpty && relaunched.events.isEmpty)
    }

    @Test func partialRefreshFailurePreservesCachedEventsForFailedCalendars() async {
        final class PartialSource: CalendarSource, @unchecked Sendable {
            private let lock = NSLock()
            var failFamily = false
            let cals = [
                CalendarInfo(id: "work", accountEmail: "a@example.com", title: "Work", isPrimary: true, isSelected: true),
                CalendarInfo(id: "family", accountEmail: "b@example.com", title: "Family", isPrimary: false, isSelected: true),
            ]
            func calendars() async throws -> [CalendarInfo] { cals }
            func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
                try await fetchEvents(in: calendars, from: from, to: to).events
            }
            func fetchEvents(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> CalendarEventsBatch {
                let fail = lock.withLock { failFamily }
                let workEv = CalendarEvent(id: "work/1", eventID: "1", calendarID: "work", accountEmail: "a@example.com",
                                           title: "Standup", start: snapshotNow, end: snapshotNow.addingTimeInterval(1800), isAllDay: false)
                let famEv = CalendarEvent(id: "family/1", eventID: "1", calendarID: "family", accountEmail: "b@example.com",
                                          title: "Dinner", start: snapshotNow.addingTimeInterval(3600), end: snapshotNow.addingTimeInterval(7200), isAllDay: false)
                if fail {
                    return CalendarEventsBatch(events: [workEv], succeededCalendarIDs: ["work"], failedCalendarIDs: ["family"], firstError: "temporary failure")
                }
                return CalendarEventsBatch(events: [workEv, famEv], succeededCalendarIDs: ["work", "family"])
            }
            func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { fatalError() }
            func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { fatalError() }
            func delete(_ event: CalendarEvent) async throws {}
        }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("partial-cal-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let src = PartialSource()
        let model = CalendarModel(source: src, cache: CalendarCacheFile(url: file), clock: { snapshotNow })
        model.retryDelay = .seconds(60)
        await model.refresh()
        await model.flushPending()
        #expect(Set(model.events.map(\.id)) == ["work/1", "family/1"])

        // Now Family fails on refresh: Work updates, Family's cached event stays intact in memory and on disk.
        src.failFamily = true
        await model.refresh()
        await model.flushPending()
        #expect(Set(model.events.map(\.id)) == ["work/1", "family/1"], "failed calendar must never wipe its previously loaded events")
        let cached = CalendarCacheFile(url: file).load()
        #expect(Set(cached?.events.map(\.id) ?? []) == ["work/1", "family/1"], "calendar.json must keep failed calendar events")
    }
}
