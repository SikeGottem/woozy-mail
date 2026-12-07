// Tests the hyper-dynamic pill: first-match-wins order, working and live windows, overdue words, late night, done elsewhere, in-place swaps, and ring motion.
import XCTest
@testable import WoozyTodoCore

private func sydney(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TodoDatabase.timeZone
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute, second: second))!
}

private let clock = PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: false)

final class HyperdynamicPillTests: XCTestCase {
    private let now = sydney(7, 14)

    private func row(_ id: Int64, _ title: String, status: String = "todo", started: Date? = nil, due: String? = nil, dueTime: String? = nil,
                     deadline: Bool = false) -> TodayRowContent {
        var row = TodayRowContent(task: TodoTask(id: id, title: title, section: "today", status: status, dueDate: due, dueTime: dueTime, startedAt: started))
        row.isDeadline = deadline
        return row
    }

    private func content(_ rows: [TodayRowContent], done: Int = 1, edit: (inout PanelContent) -> Void = { _ in }) -> PanelContent {
        var value = PanelContent()
        value.today = rows
        value.doneToday = done
        value.todayEmpty = rows.isEmpty ? (done > 0 ? .allDone(done) : .nothingSet) : .none
        edit(&value)
        return value
    }

    private func line(_ content: PanelContent, at time: Date? = nil, floor: Date? = .distantPast, recent: RecentCompletion? = nil,
                      confirmation: PillConfirmation? = nil, draft: String = "") -> PillLine? {
        pillLine(content: content, load: .loaded, confirmation: confirmation, draft: draft, now: time ?? now, liveFloor: floor, recentCompletion: recent, clock: clock)
    }

    private func working(ago minutes: Double, from time: Date? = nil) -> TodayRowContent {
        row(416, "Design club interest form", status: "in_progress", started: (time ?? now).addingTimeInterval(-minutes * 60))
    }

    // MARK: 1. Priority order

    func testEventsBeatWorking() {
        let busy = content([working(ago: 20)]) { $0.currentEventTitle = "DSGN2401 studio"; $0.currentEventUntil = "until 4:00 pm" }
        XCTAssertEqual(line(busy)?.kind, .inEvent)
        XCTAssertNil(PillDotTestable.dot(line(busy)), "no dot in an event")
        let soon = content([working(ago: 20)]) { $0.soonEventTitle = "Call Nadia"; $0.soonEventIn = "in 9 min" }
        XCTAssertEqual(line(soon)?.kind, .eventSoon)
        XCTAssertEqual(line(soon)?.tone, .secondary, "never amber")
        XCTAssertFalse(line(soon)?.live ?? true)
    }

    func testAlertBeatsWorking() {
        let alert = content([working(ago: 20)]) { $0.needsLook = 1; $0.endedBlocks = 1 }
        XCTAssertEqual(line(alert)?.kind, .alert)
        XCTAssertEqual(line(alert)?.tone, .amber)
    }

    func testWorkingBeatsOverdue() {
        let rows = [row(1, "Late thing", due: "2026-11-06"), working(ago: 20)]
        XCTAssertEqual(line(content(rows))?.kind, .working)
        XCTAssertEqual(line(content(rows))?.title, "Design club interest form")
    }

    func testOverdueBeatsLateNight() {
        let late = sydney(7, 23)
        XCTAssertEqual(line(content([row(1, "Late thing", due: "2026-11-06"), row(2, "Other")]), at: late)?.kind, .overdue)
    }

    func testLateNightBeatsReady() {
        let late = sydney(7, 23)
        let rows = [row(1, "First"), row(2, "Second")]
        XCTAssertEqual(line(content(rows), at: late)?.kind, .lateNight)
        XCTAssertEqual(line(content(rows))?.kind, .ready)
        XCTAssertEqual(line(content(rows))?.trailing, "+1 more")
    }

    func testDoneElsewhereBeatsEventsAndDraftBeatsDoneElsewhere() {
        let busy = content([row(1, "First")]) { $0.currentEventTitle = "Studio" }
        let recent = RecentCompletion(id: 9, title: "Reply to Nadia")
        XCTAssertEqual(line(busy, recent: recent)?.kind, .doneElsewhere)
        XCTAssertEqual(line(busy, recent: recent)?.title, "Done: Reply to Nadia")
        XCTAssertNil(line(busy, recent: recent)?.trailing)
        XCTAssertNotNil(line(busy, recent: recent)?.progress)
        XCTAssertEqual(line(busy, recent: recent, draft: "x")?.kind, .draft)
        XCTAssertEqual(line(busy, recent: recent, confirmation: .done(taskID: 1, title: "First"))?.kind, .doneUndo)
    }

    func testAllDoneAndNothing() {
        let done = line(content([], done: 3))
        XCTAssertEqual(done?.kind, .allDone)
        XCTAssertEqual(done?.title, "All 3 done")
        XCTAssertEqual(done?.progress, PillProgress(done: 3, total: 3))
        XCTAssertEqual(line(content([], done: 0))?.kind, .nothing)
    }

    // MARK: 2. Working window edges

    func testWorkingWindowEdges() {
        func kind(_ seconds: TimeInterval, floor: Date? = .distantPast) -> PillKind? {
            let started = now.addingTimeInterval(-seconds)
            return line(content([row(416, "Form", status: "in_progress", started: started), row(2, "Other")]), floor: floor)?.kind
        }
        XCTAssertEqual(kind(-1), .ready, "a start in the future isn't work")
        XCTAssertEqual(kind(0), .working)
        XCTAssertEqual(kind(2 * 3600 + 59 * 60), .working)
        XCTAssertEqual(kind(3 * 3600), .workingSince)
        XCTAssertEqual(kind(11 * 3600 + 59 * 60), .workingSince)
        XCTAssertEqual(kind(12 * 3600), .ready)
    }

    func testLiveFloor() {
        let rows = [working(ago: 20), row(2, "Other")]
        let unknown = line(content(rows), floor: nil)
        XCTAssertEqual(unknown?.kind, .workingSince, "an unknown wake means nothing is live")
        XCTAssertFalse(unknown?.live ?? true)
        XCTAssertNotNil(unknown?.workingSince)
        XCTAssertEqual(unknown?.trailing, "since 1:40 pm")
        XCTAssertEqual(line(content(rows), floor: now.addingTimeInterval(-10 * 60))?.kind, .workingSince, "started before the last wake")
        let live = line(content(rows), floor: now.addingTimeInterval(-60 * 60))
        XCTAssertEqual(live?.kind, .working)
        XCTAssertTrue(live?.live ?? false)
        XCTAssertEqual(live?.trailing, "20m")
        XCTAssertEqual(live?.taskID, 416)
    }

    // MARK: 3. Two in progress

    func testNewestStartWins() {
        let rows = [row(420, "Older", status: "in_progress", started: now.addingTimeInterval(-2 * 3600)),
                    row(416, "Newer", status: "in_progress", started: now.addingTimeInterval(-14 * 60))]
        let shown = line(content(rows))
        XCTAssertEqual(shown?.title, "Newer")
        XCTAssertEqual(shown?.taskID, 416)
        let trace = pillDecision(content: content(rows), load: .loaded, confirmation: nil, draft: "", now: now, liveFloor: .distantPast, clock: clock).trace
        XCTAssertEqual(trace.inProgressIDs, [420, 416])
    }

    func testANewestStartOutsideTheWindowLosesToOneInside() {
        let rows = [row(420, "Day old", status: "in_progress", started: now.addingTimeInterval(-24 * 3600)),
                    row(416, "Fresh", status: "in_progress", started: now.addingTimeInterval(-30 * 60))]
        XCTAssertEqual(line(content(rows))?.title, "Fresh")
        let trace = pillDecision(content: content(rows), load: .loaded, confirmation: nil, draft: "", now: now, liveFloor: .distantPast, clock: clock).trace
        XCTAssertEqual(trace.suppressed, ["working: 420 start 24h old"])
    }

    func testInProgressWithoutAStartIsNeverWorking() {
        let rows = [row(1, "No log", status: "in_progress"), row(2, "Other")]
        XCTAssertEqual(line(content(rows))?.kind, .ready)
        XCTAssertNil(line(content(rows))?.workingSince)
    }

    // MARK: 4. Overdue

    func testADeadlineIsNeverOverdue() {
        let rows = [row(1, "Portfolio", due: "2026-11-05", deadline: true), row(2, "Other")]
        XCTAssertEqual(line(content(rows))?.kind, .ready)
        let trace = pillDecision(content: content(rows), load: .loaded, confirmation: nil, draft: "", now: now, liveFloor: .distantPast, clock: clock).trace
        XCTAssertEqual(trace.suppressed.first?.hasPrefix("overdue: 1"), true)
    }

    func testDateOnlyDueTodayIsNotOverdueAndYesterdayIs() {
        XCTAssertEqual(line(content([row(1, "Today", due: "2026-11-07")]))?.kind, .ready)
        let yesterday = line(content([row(1, "Yesterday", due: "2026-11-06")]))
        XCTAssertEqual(yesterday?.kind, .overdue)
        XCTAssertEqual(yesterday?.trailing, "Overdue")
        XCTAssertEqual(yesterday?.tone, .amber)
    }

    func testMinutesThenClockTime() {
        let due = row(1, "Send drafts", due: "2026-11-07", dueTime: "13:00")
        XCTAssertEqual(line(content([due]), at: sydney(7, 13, 40))?.trailing, "40m late")
        XCTAssertEqual(line(content([due]), at: sydney(7, 13, 59, 30))?.trailing, "59m late")
        XCTAssertEqual(line(content([due]), at: sydney(7, 14, 0, 0))?.trailing, "1h late")
        let halfPast = row(1, "Send drafts", due: "2026-11-07", dueTime: "13:30")
        XCTAssertEqual(line(content([halfPast]), at: sydney(7, 15))?.trailing, "1h late")
        XCTAssertEqual(line(content([due]), at: sydney(7, 16, 5))?.trailing, "3h late", "the same words the open list's column uses")
        XCTAssertEqual(line(content([due]), at: sydney(7, 12, 59))?.kind, .ready)
    }

    // MARK: 5. Late night edges

    func testLateNightEdges() {
        let rows = [row(1, "First"), row(2, "Second")]
        XCTAssertEqual(line(content(rows), at: sydney(7, 21, 59))?.kind, .ready)
        let late = line(content(rows), at: sydney(7, 22, 0))
        XCTAssertEqual(late?.kind, .lateNight)
        XCTAssertNil(late?.trailing, "no counts late at night")
        XCTAssertTrue(late?.dimRing ?? false)
        XCTAssertNotNil(late?.progress)
        XCTAssertEqual(line(content(rows), at: sydney(8, 3, 59))?.kind, .lateNight)
        XCTAssertEqual(line(content(rows), at: sydney(8, 4, 0))?.kind, .ready)
    }

    func testLateNightNeverHidesTheStatesAboveIt() {
        let late = sydney(7, 23)
        XCTAssertEqual(line(content([working(ago: 20, from: late)]), at: late)?.kind, .working)
        XCTAssertEqual(line(content([row(1, "Due", due: "2026-11-06")]), at: late)?.kind, .overdue)
        XCTAssertEqual(line(content([row(1, "One")]) { $0.needsLook = 2 }, at: late)?.kind, .alert)
        XCTAssertEqual(line(content([row(1, "One")]) { $0.currentEventTitle = "Gig" }, at: late)?.kind, .inEvent)
        XCTAssertEqual(line(content([row(1, "One")]) { $0.soonEventTitle = "Gig"; $0.soonEventIn = "in 5 min" }, at: late)?.kind, .eventSoon)
    }

    // MARK: 6. Done elsewhere

    private func last(_ id: Int64, secondsAgo: TimeInterval) -> LastCompletion {
        LastCompletion(id: id, title: "Task \(id)", completedAt: now.addingTimeInterval(-secondsAgo))
    }

    func testDoneElsewhereFiresOnAFreshPlusOne() {
        var tracker = ElsewhereTracker()
        let said = tracker.noteReload(cause: .dbReload, previousDone: 2, newDone: 3, last: last(7, secondsAgo: 30), now: now, confirmationActive: false)
        XCTAssertEqual(said, RecentCompletion(id: 7, title: "Task 7"))
        XCTAssertEqual(tracker.current(now: now.addingTimeInterval(3.9)), said)
        XCTAssertNil(tracker.current(now: now.addingTimeInterval(4)), "the hold runs out at 4 s")
        tracker.expire(now: now.addingTimeInterval(4))
        XCTAssertNil(tracker.held)
        XCTAssertTrue(tracker.celebrated.contains(7))
    }

    func testDoneElsewhereRefusals() {
        func fires(_ cause: PillCause = .dbReload, previous: Int? = 2, new: Int = 3, ago: TimeInterval = 30, confirmation: Bool = false,
                   prepare: (inout ElsewhereTracker) -> Void = { _ in }) -> Bool {
            var tracker = ElsewhereTracker()
            prepare(&tracker)
            return tracker.noteReload(cause: cause, previousDone: previous, newDone: new, last: last(7, secondsAgo: ago), now: now, confirmationActive: confirmation) != nil
        }
        XCTAssertTrue(fires())
        XCTAssertFalse(fires(new: 4), "+2 moves the ring with no words")
        XCTAssertFalse(fires(ago: 121), "older than 120 s")
        XCTAssertFalse(fires(.firstLoad))
        XCTAssertFalse(fires(previous: nil), "nothing to compare on a first read")
        XCTAssertFalse(fires(.wake))
        XCTAssertFalse(fires(.dayBoundary))
        XCTAssertFalse(fires(confirmation: true))
        XCTAssertFalse(fires { $0.noteDone(7) }, "already celebrated")
    }

    func testAPanelDoneThenItsEchoIsNotNewsAndUndoMakesItEligible() {
        var tracker = ElsewhereTracker()
        tracker.noteDone(7)
        XCTAssertNil(tracker.noteReload(cause: .dbReload, previousDone: 2, newDone: 3, last: last(7, secondsAgo: 2), now: now, confirmationActive: false))
        XCTAssertEqual(tracker.lastRefusal, "done_elsewhere: 7 already shown")
        tracker.noteUndo(7)
        XCTAssertNil(tracker.noteReload(cause: .dbReload, previousDone: 3, newDone: 2, last: nil, now: now, confirmationActive: false))
        XCTAssertNotNil(tracker.noteReload(cause: .dbReload, previousDone: 2, newDone: 3, last: last(7, secondsAgo: 5), now: now, confirmationActive: false))
    }

    func testCelebratedResetsAtSydneyMidnight() {
        var tracker = ElsewhereTracker()
        tracker.rollDay(now: sydney(7, 23, 59))
        tracker.noteDone(7)
        tracker.rollDay(now: sydney(7, 23, 59, 59))
        XCTAssertTrue(tracker.celebrated.contains(7))
        tracker.rollDay(now: sydney(8, 0, 0, 1))
        XCTAssertTrue(tracker.celebrated.isEmpty)
    }

    // MARK: 7. In place

    func testTicksAndRingChangesStayInPlace() {
        let a = PillLine(title: "Form", trailing: "24m", progress: PillProgress(done: 1, total: 3), kind: .working, taskID: 416, live: true)
        var b = a
        b.trailing = "25m"
        XCTAssertTrue(pillChangeIsInPlace(from: a, to: b))
        b.trailing = "1h 00m"
        XCTAssertTrue(pillChangeIsInPlace(from: a, to: b), "59m to 1h 00m is still a tick")
        var ring = a
        ring.progress = PillProgress(done: 2, total: 3)
        XCTAssertTrue(pillChangeIsInPlace(from: a, to: ring))
        let soon = PillLine(title: "Call", trailing: "in 9 min", kind: .eventSoon)
        var sooner = soon
        sooner.trailing = "in 8 min"
        XCTAssertTrue(pillChangeIsInPlace(from: soon, to: sooner))
        let late = PillLine(title: "Send", trailing: "40m late", tone: .amber, kind: .overdue, taskID: 1)
        var later = late
        later.trailing = "41m late"
        XCTAssertTrue(pillChangeIsInPlace(from: late, to: later))
        later.trailing = "Overdue"
        XCTAssertFalse(pillChangeIsInPlace(from: late, to: later), "new words take the swap")
    }

    func testKindOrTaskChangesSwap() {
        let a = PillLine(title: "Form", trailing: "24m", kind: .working, taskID: 416, live: true)
        var b = a
        b.kind = .workingSince
        b.live = false
        XCTAssertFalse(pillChangeIsInPlace(from: a, to: b))
        var c = a
        c.taskID = 420
        XCTAssertFalse(pillChangeIsInPlace(from: a, to: c))
        XCTAssertFalse(pillChangeIsInPlace(from: nil, to: a))
    }

    // MARK: 8. Ring motion

    func testRingSpringsOnlyWhenDoneRises() {
        let two = PillProgress(done: 2, total: 5)
        XCTAssertEqual(pillRingMotion(from: two, to: PillProgress(done: 3, total: 5), snap: false, reduceMotion: false), .spring)
        XCTAssertEqual(pillRingMotion(from: two, to: PillProgress(done: 2, total: 6), snap: false, reduceMotion: false), .smooth, "a task added")
        XCTAssertEqual(pillRingMotion(from: two, to: PillProgress(done: 1, total: 5), snap: false, reduceMotion: false), .smooth, "an undo")
        XCTAssertEqual(pillRingMotion(from: two, to: PillProgress(done: 2, total: 4), snap: false, reduceMotion: false), .smooth, "a task left, done didn't rise")
        XCTAssertEqual(pillRingMotion(from: two, to: PillProgress(done: 3, total: 5), snap: true, reduceMotion: false), .none)
        XCTAssertEqual(pillRingMotion(from: two, to: PillProgress(done: 3, total: 5), snap: false, reduceMotion: true), .none)
        XCTAssertEqual(pillRingMotion(from: two, to: two, snap: false, reduceMotion: false), .none)
        XCTAssertTrue(PillCause.wake.snapsRing && PillCause.firstLoad.snapsRing && PillCause.dayBoundary.snapsRing)
        XCTAssertFalse(PillCause.dbReload.snapsRing)
    }

    // MARK: 10. Words

    func testElapsedAndSinceWordsInSydney() {
        let start = sydney(7, 9, 40)
        XCTAssertEqual(elapsedWords(since: start, now: start.addingTimeInterval(59)), "0m")
        XCTAssertEqual(elapsedWords(since: start, now: start.addingTimeInterval(59 * 60)), "59m")
        XCTAssertEqual(elapsedWords(since: start, now: start.addingTimeInterval(60 * 60)), "1h 00m")
        XCTAssertEqual(sinceWords(start, clock: clock), "since 9:40 am")
        XCTAssertEqual(sinceWords(sydney(7, 21, 5), clock: clock), "since 9:05 pm")
        XCTAssertEqual(sinceWords(start, clock: PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: true)), "since 09:40")
    }

    func testLogKeysAreStable() {
        XCTAssertEqual(PillKind.allCases.map(\.rawValue), ["loading", "cant_read", "done_undo", "added", "note", "draft", "done_elsewhere", "in_event",
                                                           "event_soon", "alert", "working", "working_since", "overdue", "ready", "late_night",
                                                           "approvals", "suggested", "all_done", "nothing"])
    }
}

/// The ring's dot as the view reads it, from the line alone.
private enum PillDotTestable {
    static func dot(_ line: PillLine?) -> String? {
        switch line?.kind {
        case .working?: "live"
        case .workingSince?: "still"
        default: nil
        }
    }
}

final class LastCompletionTests: XCTestCase {
    func testTheSnapshotNamesTheNewestOfTodaysCompletions() throws {
        let url = try TestDB.makeCopy()
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let before = try TodoDatabase(url: url).loadSnapshot(now: now).doneToday
        TestDB.exec(url, """
            INSERT INTO tasks (title, section, status, priority, completed_at) VALUES ('Older done', 'today', 'done', 'medium', '\(formatter.string(from: now.addingTimeInterval(-90)))');
            INSERT INTO tasks (title, section, status, priority, completed_at) VALUES ('Newest done', 'today', 'done', 'medium', '\(formatter.string(from: now.addingTimeInterval(-5)))');
            """)
        let snapshot = try TodoDatabase(url: url).loadSnapshot(now: now)
        XCTAssertEqual(snapshot.doneToday, before + 2)
        XCTAssertEqual(snapshot.lastCompletion?.title, "Newest done")
        XCTAssertEqual(snapshot.lastCompletion.map { Int(now.timeIntervalSince($0.completedAt)) }, 5)
    }
}

extension HyperdynamicPillTests {
    // MARK: Review fixes

    func testAnUndoBeforeTheDoneLandsIsNeverSaidAndAReversalStopsTheHold() {
        var tracker = ElsewhereTracker()
        // His Done in the panel, then Undo while the done write is still in flight.
        tracker.noteDone(7)
        tracker.dropHold(7)
        XCTAssertNil(tracker.noteReload(cause: .dbReload, previousDone: 2, newDone: 3, last: last(7, secondsAgo: 1), now: now, confirmationActive: false),
                     "the poll reading the done write is an echo, not news")
        XCTAssertTrue(tracker.celebrated.contains(7), "still not eligible until the reversal lands")
        tracker.noteUndo(7)
        XCTAssertNil(tracker.noteReload(cause: .dbReload, previousDone: 3, newDone: 2, last: last(6, secondsAgo: 600), now: now, confirmationActive: false))
        XCTAssertNil(tracker.held)
        XCTAssertNil(tracker.current(now: now))
    }

    func testAnAgentDoneReversedWithinTheHoldStopsAtOnce() {
        var tracker = ElsewhereTracker()
        XCTAssertNotNil(tracker.noteReload(cause: .dbReload, previousDone: 2, newDone: 3, last: last(7, secondsAgo: 5), now: now, confirmationActive: false))
        XCTAssertNotNil(tracker.current(now: now.addingTimeInterval(1)))
        tracker.noteReload(cause: .dbReload, previousDone: 3, newDone: 2, last: last(6, secondsAgo: 600), now: now.addingTimeInterval(1), confirmationActive: false)
        XCTAssertNil(tracker.held, "a done that's been reversed is not said for the rest of the 4 s")
        XCTAssertNil(tracker.current(now: now.addingTimeInterval(1)))
    }

    func testAHoldOutlivesAnUnchangedPollButNotANewerDone() {
        var tracker = ElsewhereTracker()
        tracker.noteReload(cause: .dbReload, previousDone: 2, newDone: 3, last: last(7, secondsAgo: 5), now: now, confirmationActive: false)
        tracker.noteReload(cause: .dbReload, previousDone: 3, newDone: 3, last: last(7, secondsAgo: 7), now: now.addingTimeInterval(2), confirmationActive: false)
        XCTAssertEqual(tracker.held?.id, 7)
        // Two more at once: the ring moves with no words, and task 7 is no longer the latest.
        tracker.noteReload(cause: .dbReload, previousDone: 3, newDone: 5, last: last(9, secondsAgo: 1), now: now.addingTimeInterval(3), confirmationActive: false)
        XCTAssertNil(tracker.held)
    }

    func testLateNightComingOnOrOffPrintsInPlace() {
        let ready = PillLine(title: "Form", trailing: "+2 more", progress: PillProgress(done: 1, total: 3), kind: .ready, taskID: 416)
        let night = PillLine(title: "Form", progress: PillProgress(done: 1, total: 3), kind: .lateNight, taskID: 416, dimRing: true)
        XCTAssertTrue(pillChangeIsInPlace(from: ready, to: night))
        XCTAssertTrue(pillChangeIsInPlace(from: night, to: ready))
        var other = night
        other.taskID = 420
        other.title = "Other"
        XCTAssertFalse(pillChangeIsInPlace(from: ready, to: other), "a different task still swaps")
        let overdue = PillLine(title: "Form", trailing: "Overdue", tone: .amber, progress: PillProgress(done: 1, total: 3), kind: .overdue, taskID: 416)
        XCTAssertFalse(pillChangeIsInPlace(from: overdue, to: night))
    }

    func testLatenessIsSaidTheSameInThePillAndTheList() {
        XCTAssertEqual(lateWords(minutes: 40), "40m late")
        XCTAssertEqual(lateWords(minutes: 59), "59m late")
        XCTAssertEqual(lateWords(minutes: 60), "1h late")
        XCTAssertEqual(lateWords(minutes: 11 * 60 + 5), "11h late")
    }
}
