// Tests the pill state log: one line per change of reading, none for ticks or identical polls, rollover at 5 MB, no draft text, silent failures.
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class PillStateLogTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pill-log-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private var logURL: URL { directory.appendingPathComponent(PillStateLog.fileName) }

    private func lines(_ url: URL? = nil) -> [[String: Any]] {
        guard let text = try? String(contentsOf: url ?? logURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    /// Daytime, so the pill's late-night reading never stands in for the one under test.
    private let now = Date().addingTimeInterval(isLateNight(Date()) ? -6 * 3600 : 0)

    private func model(_ snapshot: PanelSnapshot) -> PanelModel {
        let model = PanelModel(snapshot: snapshot, readout: .absent(.noFile), now: now, form: .pill, isKey: false, isSample: false)
        model.liveFloor = .distantPast
        return model
    }

    private func task(_ id: Int64, _ title: String, started: Date? = nil) -> TodoTask {
        TodoTask(id: id, title: title, section: "today", status: started == nil ? "todo" : "in_progress", startedAt: started)
    }

    func testOneLinePerChangeOfReadingAndNoneForRecomputes() async {
        let model = model(PanelSnapshot(today: [task(1, "First"), task(2, "Second")], doneToday: 1))
        let log = PillStateLog(url: logURL)
        model.pillLog = log
        model.syncPill()
        model.syncPill()
        model.syncPill()
        log.flush()
        XCTAssertEqual(lines().count, 1)
        XCTAssertEqual(lines().first?["kind"] as? String, "ready")
        XCTAssertEqual(lines().first?["task_id"] as? Int, 1)
        XCTAssertEqual((lines().first?["progress"] as? [String: Int])?["total"], 3)

        // The same reading with the ring moved: nothing.
        model.present(merge(PanelSnapshot(today: [task(1, "First"), task(2, "Second")], doneToday: 2), .absent(.noFile), now: now), cause: .firstLoad)
        model.syncPill()
        log.flush()
        XCTAssertEqual(lines().count, 1)

        // A new reading: one line, with where it came from.
        let started = now.addingTimeInterval(-14 * 60)
        model.present(merge(PanelSnapshot(today: [task(1, "First", started: started), task(2, "Second")], doneToday: 2), .absent(.noFile), now: now), cause: .background)
        model.syncPill()
        model.syncPill()
        log.flush()
        let all = lines()
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all.last?["kind"] as? String, "working")
        XCTAssertEqual(all.last?["prev"] as? String, "ready")
        XCTAssertEqual(all.last?["live"] as? Bool, true)
        XCTAssertEqual(all.last?["in_progress_ids"] as? [Int], [1])
        XCTAssertNotNil(all.last?["prev_ms"])
        XCTAssertNotNil(all.last?["started_at"])
        XCTAssertEqual((all.last?["ts"] as? String)?.hasSuffix("+11:00") ?? false || (all.last?["ts"] as? String)?.hasSuffix("+10:00") ?? false, true)
    }

    func testTicksWriteNothing() async {
        // A tick reads the real clock, so this one starts on it too. Working shows at any hour.
        let real = Date()
        let model = PanelModel(snapshot: PanelSnapshot(today: [task(1, "First", started: real.addingTimeInterval(-14 * 60))], doneToday: 1),
                               readout: .absent(.noFile), now: real, form: .pill, isKey: false, isSample: false)
        model.liveFloor = .distantPast
        let log = PillStateLog(url: logURL)
        model.pillLog = log
        model.syncPill()
        await model.clockTick()
        await model.clockTick()
        log.flush()
        XCTAssertEqual(lines().count, 1)
    }

    func testDraftTextNeverAppears() {
        let model = model(PanelSnapshot(today: [task(1, "First")]))
        let log = PillStateLog(url: logURL)
        model.pillLog = log
        model.draft = "ring the dentist about the secret thing"
        model.syncPill()
        log.flush()
        let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        XCTAssertFalse(text.contains("dentist"))
        XCTAssertEqual(lines().first?["kind"] as? String, "draft")
        XCTAssertEqual(lines().first?["draft_len"] as? Int, "ring the dentist about the secret thing".count)
        XCTAssertNil(lines().first?["title"])
    }

    func testRollsOverAtTheLimit() {
        let log = PillStateLog(url: logURL, maxBytes: 600)
        for _ in 0..<12 { log.marker("wake") }
        log.flush()
        let rolled = URL(fileURLWithPath: logURL.path + ".1")
        XCTAssertTrue(FileManager.default.fileExists(atPath: rolled.path))
        let size = ((try? FileManager.default.attributesOfItem(atPath: logURL.path))?[.size] as? NSNumber)?.intValue ?? .max
        XCTAssertLessThanOrEqual(size, 600)
        XCTAssertFalse(lines(rolled).isEmpty)
        XCTAssertEqual(PillStateLog.defaultMaxBytes, 5 * 1024 * 1024)
    }

    func testAFailedWriteIsSilent() {
        // A file where the directory should be: every write fails, and nothing throws.
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let blocker = directory.appendingPathComponent("blocked")
        FileManager.default.createFile(atPath: blocker.path, contents: Data("x".utf8))
        let log = PillStateLog(url: blocker.appendingPathComponent(PillStateLog.fileName))
        log.marker("launch")
        log.state(PillLogEntry(line: PillLine(title: "x", kind: .ready), previousKind: nil, previousMilliseconds: nil, cause: .dbReload, trace: PillTrace(),
                               liveFloor: nil, draftLength: nil, plan: "absent", calendarStale: false, intakeStale: false, form: "pill", reduceMotion: false))
        log.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: blocker.appendingPathComponent(PillStateLog.fileName).path))
    }

    func testNothingIsWrittenOnTheSnapshotPath() {
        let model = model(PanelSnapshot(today: [task(1, "First")]))
        XCTAssertNil(model.pillLog, "the --snapshot model has no log unless one is handed to it")
        model.syncPill()
    }

    func testMarkersAndTheDefaultPathFollowTheHome() {
        let log = PillStateLog(url: logURL)
        log.marker("sleep")
        log.flush()
        XCTAssertEqual(lines().first?["type"] as? String, "marker")
        XCTAssertEqual(lines().first?["event"] as? String, "sleep")
        XCTAssertEqual(PillStateLog.defaultURL(environment: ["WOOZY_TODO_HOME": "/tmp/wt-home"]).path, "/tmp/wt-home/pill-states.jsonl")
    }

    func testReopensIfLogFileIsRemovedExternally() throws {
        let log = PillStateLog(url: logURL)
        log.marker("first")
        log.flush()
        XCTAssertEqual(lines().count, 1)

        try FileManager.default.removeItem(at: logURL)
        log.marker("second")
        log.flush()
        XCTAssertEqual(lines().count, 1)
        XCTAssertEqual(lines().first?["event"] as? String, "second")
    }
}

private struct NoPlanSource: PlanSource {
    func read(now: Date) async -> PlanReadout { .absent(.noFile) }
}

/// The review fixes on the model: midnight reads the new day, and coming back to the Mac moves the live floor up to now.
@MainActor
final class PillReturnAndMidnightTests: XCTestCase {
    func testTheLiveFloorIsNeverMoreThanAMinuteBeforeAReturn() {
        let now = Date()
        let powerNap = now.addingTimeInterval(-2 * 3600)
        XCTAssertEqual(PanelModel.floorAfterReturn(kernel: powerNap, previous: nil, now: now), now.addingTimeInterval(-60),
                       "an earlier dark wake isn't when he came back")
        XCTAssertEqual(PanelModel.floorAfterReturn(kernel: nil, previous: now.addingTimeInterval(-30), now: now), now.addingTimeInterval(-30))
        let model = PanelModel(snapshot: PanelSnapshot(today: [TodoTask(id: 1, title: "Form", section: "today", status: "in_progress",
                                                                        startedAt: now.addingTimeInterval(-20 * 60))], doneToday: 1),
                               readout: .absent(.noFile), now: now, form: .pill, isKey: false, isSample: false)
        model.liveFloor = .distantPast
        if !isLateNight(now) { XCTAssertEqual(model.pill?.kind, .working) }
        model.noteScreenAway(at: now.addingTimeInterval(-5 * 60))
        model.noteScreenBack(at: now)
        XCTAssertEqual(model.liveFloor, .distantPast, "a five-minute lock is a pause, not leaving the work")
        if !isLateNight(now) { XCTAssertEqual(model.pill?.kind, .working) }
        model.noteScreenAway(at: now.addingTimeInterval(-40 * 60))
        model.noteScreenBack(at: now)
        XCTAssertEqual(model.liveFloor, now.addingTimeInterval(-60))
        XCTAssertEqual(model.pill?.kind, .workingSince, "after the screen was away, a timer started before it isn't live")
    }

    func testMidnightReloadsTheDatabaseAsADayBoundary() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let master = root.appendingPathComponent(".data/woozy-copy.db")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-midnight-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("woozy.db")
        if FileManager.default.fileExists(atPath: master.path) {
            try FileManager.default.copyItem(at: master, to: copy)
        } else {
            try TodoDatabase(url: copy).createIfMissing()
        }
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: copy)), planSource: NoPlanSource())
        await model.refresh()
        XCTAssertEqual(model.loadState, .loaded)
        await model.clockTick(dayChanged: true)
        XCTAssertFalse(model.nextReloadIsDayBoundary, "the new day was read from the database, not rebuilt from yesterday's snapshot")
        XCTAssertEqual(model.pillCause, .dayBoundary)
        XCTAssertTrue(model.ringSnaps)
        await model.clockTick()
        XCTAssertEqual(model.pillCause, .clockTick)
    }
}
