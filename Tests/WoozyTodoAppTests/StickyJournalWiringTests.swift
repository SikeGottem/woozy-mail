// Tests the sticky journal in the panel's model on a temp home: opening (and moving the old note in), saving to today's file, earlier days read-only, stepping, and the day rolling over while he edits.
import Foundation
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class StickyJournalWiringTests: XCTestCase {
    private var home: URL!
    private var now = Date()

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-journal-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 15, minute: 0))!
    }

    private func sticky() async -> StickyNote {
        let sticky = StickyNote()
        sticky.saveDelay = .milliseconds(10)
        sticky.clock = { [unowned self] in self.now }
        sticky.attach(home: home)
        await sticky.settled()
        return sticky
    }

    private func onDisk(_ day: String) -> String? { StickyJournal.file(day: day, home: home).read() }

    func testOpeningMovesTheOldNoteInAndReadsToday() async throws {
        let legacy = home.appendingPathComponent("sticky.md")
        try Data("from the old note".utf8).write(to: legacy)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-86_400 * 2)], ofItemAtPath: legacy.path)
        try StickyJournal.file(day: "2026-11-11", home: home).write("today so far")
        let sticky = await sticky()
        XCTAssertEqual(sticky.editingDay, "2026-11-11")
        XCTAssertEqual(sticky.text, "today so far")
        XCTAssertEqual(sticky.pastDays, ["2026-11-09"])
        XCTAssertEqual(onDisk("2026-11-09"), "from the old note")
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("sticky.md.migrated").path))
    }

    func testTypingSavesToTodaysFileAndAnEmptyDayIsNeverCreated() async throws {
        let sticky = await sticky()
        sticky.save()
        await sticky.settled()
        XCTAssertNil(onDisk("2026-11-11"))
        sticky.edited("first words")
        await sticky.settled()
        XCTAssertEqual(onDisk("2026-11-11"), "first words")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("sticky.md").path), "the old single file is retired")
    }

    func testEarlierDaysAreReadOnlyAndSteppingSkipsEmptyDays() async throws {
        try StickyJournal.file(day: "2026-11-05", home: home).write("the fifth")
        try StickyJournal.file(day: "2026-11-08", home: home).write("   ")
        try StickyJournal.file(day: "2026-11-09", home: home).write("Call the dentist")
        let sticky = await sticky()
        sticky.edited("today")
        await sticky.settled()
        XCTAssertTrue(sticky.canStepBack)
        sticky.step(back: true)
        try await waitFor { sticky.shownDay == "2026-11-09" }
        XCTAssertEqual(sticky.pastText, "Call the dentist")
        sticky.hoverLine = 0
        XCTAssertNil(sticky.offerLine(now: now), "no Make task on an earlier day, even on a task-like line")
        sticky.step(back: true)
        try await waitFor { sticky.shownDay == "2026-11-05" }
        XCTAssertFalse(sticky.canStepBack, "the blank 8th was skipped and the 5th is the first")
        sticky.step(back: false)
        try await waitFor { sticky.shownDay == "2026-11-09" }
        sticky.step(back: false)
        try await waitFor { sticky.shownDay == nil }
        XCTAssertEqual(sticky.text, "today")
        XCTAssertEqual(onDisk("2026-11-09"), "Call the dentist", "reading never writes")
    }

    func testMakeTaskRefusesOnAnEarlierDay() async throws {
        let model = PanelModel(snapshot: PanelSnapshot(), readout: .absent(.noFile), now: now, form: .panel, isKey: true, moreOpen: false, isSample: false)
        model.sticky.showJournalForSnapshot(today: "", day: "2026-11-11", pastDays: ["2026-11-09"], shown: "2026-11-09", shownText: "Call the dentist")
        model.makeTask(fromStickyLine: 0)
        XCTAssertFalse(model.sticky.making)
    }

    func testTheDayRollingOverWhileHeEditsNeverMovesHisWords() async throws {
        let sticky = await sticky()
        sticky.focus = .note
        sticky.edited("late night thought")
        await sticky.settled()
        // 4 am passes while he is still typing.
        now = now.addingTimeInterval(14 * 3600)
        sticky.poll()
        sticky.edited("late night thought, finished")
        await sticky.settled()
        XCTAssertEqual(sticky.editingDay, "2026-11-11", "still the day it began on")
        XCTAssertEqual(onDisk("2026-11-11"), "late night thought, finished")
        XCTAssertNil(onDisk("2026-11-12"))
        // Focus leaves: now the panel moves to the new day's empty note.
        sticky.focus = nil
        sticky.focusLeft()
        try await waitFor { sticky.editingDay == "2026-11-12" }
        await sticky.settled()
        XCTAssertEqual(sticky.text, "")
        XCTAssertEqual(sticky.pastDays, ["2026-11-11"])
        XCTAssertEqual(onDisk("2026-11-11"), "late night thought, finished")
        XCTAssertNil(onDisk("2026-11-12"), "an empty day is never created")
    }

    func testShiftReturnAfterTheDayHasMovedOnLandsOnTheNewDay() async throws {
        let sticky = await sticky()
        sticky.append("yesterday's line")
        await sticky.settled()
        now = now.addingTimeInterval(20 * 3600)
        sticky.append("today's line")
        await sticky.settled()
        XCTAssertEqual(onDisk("2026-11-11"), "yesterday's line")
        XCTAssertEqual(onDisk("2026-11-12"), "today's line")
    }

    func testAnAgentAppendToTodayMergesIntoHisEdit() async throws {
        let sticky = await sticky()
        sticky.saveDelay = .seconds(60)
        sticky.edited("his line")
        try StickyJournal.file(day: "2026-11-11", home: home).write("from Claude\n")
        sticky.poll()
        await sticky.settled()
        XCTAssertEqual(Set(sticky.text.components(separatedBy: "\n")).intersection(["his line", "from Claude"]).count, 2)
        XCTAssertEqual(onDisk("2026-11-11"), sticky.text)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("never happened")
    }
}
