// Tests the sticky journal's shared rules: the 4 am Sydney journal day (midnight and daylight saving), file naming, the days with notes, stepping, and moving the old sticky.md in.
import Foundation
import XCTest
@testable import WoozyTodoCore

final class StickyJournalTests: XCTestCase {
    private let sydney = TodoDatabase.timeZone

    private func sydneyTime(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = sydney
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func home() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("woozy-journal-\(UUID().uuidString)")
    }

    // MARK: The day

    func testTheDayStartsAtFourAm() {
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 12, 3, 59)), "2026-11-11")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 12, 4, 0)), "2026-11-12")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 12, 23, 59)), "2026-11-12")
    }

    func testANoteAtOneAmBelongsToTheEveningBeforeAcrossMidnightAndMonths() {
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 11, 23, 30)), "2026-11-11")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 12, 0, 30)), "2026-11-11")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 12, 1, 0)), "2026-11-11")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2027, 1, 1, 2, 0)), "2026-12-31")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 3, 1, 3, 0)), "2026-02-28")
    }

    func testDaylightSavingChangesDoNotMoveTheBoundary() {
        // Clocks go forward 2 am to 3 am on Sun 4 Oct 2026, and back 3 am to 2 am on Sun 5 Apr 2026.
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 10, 4, 3, 30)), "2026-10-03")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 10, 4, 3, 59)), "2026-10-03")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 10, 4, 4, 0)), "2026-10-04")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 4, 5, 2, 30)), "2026-04-04")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 4, 5, 3, 59)), "2026-04-04")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 4, 5, 4, 0)), "2026-04-05")
        // Moment by moment across the spring-forward night: never a day early or a day late.
        var moment = sydneyTime(2026, 10, 3, 22, 0)
        while moment < sydneyTime(2026, 10, 4, 6, 0) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = sydney
            let hour = calendar.component(.hour, from: moment)
            let calendarDay = Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: sydney).string(from: moment)
            if hour >= 4 { XCTAssertEqual(StickyJournal.day(of: moment), calendarDay) } else {
                XCTAssertEqual(StickyJournal.day(of: moment), calendarDay == "2026-10-04" ? "2026-10-03" : calendarDay == "2026-10-03" ? "2026-10-02" : "?")
            }
            moment = moment.addingTimeInterval(15 * 60)
        }
    }

    func testLabels() {
        XCTAssertEqual(StickyJournal.label("2026-11-09"), "Mon 9 Nov")
        XCTAssertEqual(StickyJournal.spokenLabel("2026-11-09"), "Monday 9 November")
        XCTAssertTrue(StickyJournal.isDay("2026-11-09"))
        XCTAssertFalse(StickyJournal.isDay("2026-13-09"))
        XCTAssertFalse(StickyJournal.isDay("notes"))
    }

    // MARK: Files

    func testOneFilePerDayInTheFolderUnderTheHomesLock() {
        let home = URL(fileURLWithPath: "/tmp/h")
        let file = StickyJournal.file(day: "2026-11-11", home: home)
        XCTAssertEqual(file.url.path, "/tmp/h/sticky/2026-11-11.md")
        XCTAssertEqual(file.lockURL.path, "/tmp/h/sticky.lock", "the engine's lock, not one inside sticky/")
        XCTAssertEqual(StickyJournal.defaultHome(environment: ["WOOZY_TODO_HOME": "/tmp/h"], homeDirectory: "/tmp/x-home").path, "/tmp/h")
    }

    func testDaysWithNotesSkipBlankFilesAndOtherNames() throws {
        let home = home()
        try StickyJournal.file(day: "2026-11-05", home: home).write("a")
        try StickyJournal.file(day: "2026-11-07", home: home).write("  \n")
        try StickyJournal.file(day: "2026-11-09", home: home).write("b\n")
        try StickyFile(url: StickyJournal.folder(home: home).appendingPathComponent("notes.md")).write("x")
        XCTAssertEqual(StickyJournal.days(home: home), ["2026-11-05", "2026-11-09"])
        XCTAssertEqual(StickyJournal.days(home: self.home()), [], "no folder, no days")
    }

    func testSteppingSkipsDaysWithNoNote() {
        let days = ["2026-11-01", "2026-11-05", "2026-11-09"]
        XCTAssertEqual(StickyJournal.step(from: "2026-11-11", back: true, in: days), "2026-11-09")
        XCTAssertEqual(StickyJournal.step(from: "2026-11-09", back: true, in: days), "2026-11-05")
        XCTAssertEqual(StickyJournal.step(from: "2026-11-05", back: false, in: days), "2026-11-09")
        XCTAssertNil(StickyJournal.step(from: "2026-11-01", back: true, in: days))
        XCTAssertNil(StickyJournal.step(from: "2026-11-09", back: false, in: days), "forward past the newest is today's note")
    }

    // MARK: Moving the old note in

    private func legacy(_ home: URL, _ text: String, modified: Date) throws -> URL {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let url = home.appendingPathComponent("sticky.md")
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        return url
    }

    func testANonEmptyNoteGoesToTheDayOfItsLastChangeAndIsRenamed() throws {
        let home = home()
        _ = try legacy(home, "old line\nsecond", modified: sydneyTime(2026, 11, 10, 1, 30))
        XCTAssertEqual(try StickyJournal.migrate(home: home), .moved(day: "2026-11-09"), "1:30 am belongs to the evening before")
        XCTAssertEqual(StickyJournal.file(day: "2026-11-09", home: home).read(), "old line\nsecond")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("sticky.md").path))
        XCTAssertEqual(StickyFile(url: home.appendingPathComponent("sticky.md.migrated")).read(), "old line\nsecond", "kept, never deleted")
    }

    func testAnEmptyNoteIsOnlyRenamed() throws {
        let home = home()
        _ = try legacy(home, " \n", modified: Date())
        XCTAssertEqual(try StickyJournal.migrate(home: home), .renamedEmpty)
        XCTAssertEqual(StickyJournal.days(home: home), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: StickyJournal.folder(home: home).path), "no empty day is ever created")
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("sticky.md.migrated").path))
    }

    func testAlreadyMovedIsNothingAndRunningTwiceIsSafe() throws {
        let home = home()
        XCTAssertEqual(try StickyJournal.migrate(home: home), .nothing)
        _ = try legacy(home, "once", modified: sydneyTime(2026, 11, 9, 12, 0))
        XCTAssertEqual(try StickyJournal.migrate(home: home), .moved(day: "2026-11-09"))
        XCTAssertEqual(try StickyJournal.migrate(home: home), .nothing)
        XCTAssertEqual(StickyJournal.file(day: "2026-11-09", home: home).read(), "once", "not added twice")
    }

    func testADayFileAlreadyThereIsAppendedToWithANewline() throws {
        let home = home()
        try StickyJournal.file(day: "2026-11-09", home: home).write("from Claude")
        _ = try legacy(home, "his old note", modified: sydneyTime(2026, 11, 9, 12, 0))
        try StickyFile(url: home.appendingPathComponent("sticky.md.migrated")).write("an earlier move")
        XCTAssertEqual(try StickyJournal.migrate(home: home), .moved(day: "2026-11-09"))
        XCTAssertEqual(StickyJournal.file(day: "2026-11-09", home: home).read(), "from Claude\nhis old note")
        XCTAssertEqual(StickyFile(url: home.appendingPathComponent("sticky.md.migrated")).read(), "an earlier move", "an older .migrated is never overwritten")
        XCTAssertEqual(StickyFile(url: home.appendingPathComponent("sticky.md.migrated.1")).read(), "his old note")
    }

    func testARunThatStoppedBeforeTheRenameDoesNotAddTheTextTwice() throws {
        let home = home()
        try StickyJournal.file(day: "2026-11-09", home: home).write("from Claude\nhis old note\n")
        _ = try legacy(home, "his old note", modified: sydneyTime(2026, 11, 9, 12, 0))
        XCTAssertEqual(try StickyJournal.migrate(home: home), .moved(day: "2026-11-09"))
        XCTAssertEqual(StickyJournal.file(day: "2026-11-09", home: home).read(), "from Claude\nhis old note\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("sticky.md").path))
    }

    func testOneNewlineBetweenNeverABlankLine() throws {
        let home = home()
        try StickyJournal.file(day: "2026-11-09", home: home).write("ends with a newline\n")
        _ = try legacy(home, "moved", modified: sydneyTime(2026, 11, 9, 12, 0))
        _ = try StickyJournal.migrate(home: home)
        XCTAssertEqual(StickyJournal.file(day: "2026-11-09", home: home).read(), "ends with a newline\nmoved")
    }

    // MARK: The engine's own boundary cases (engine/tests/test_sticky.py, DayBoundary), so the two sides agree

    private func at(_ iso: String) -> Date { Formatters.iso8601(fractional: false).date(from: iso)! }

    func testEngineCasesTheDayStartsAtFour() {
        XCTAssertEqual(StickyJournal.day(of: at("2026-11-11T03:59:59+11:00")), "2026-11-10")
        XCTAssertEqual(StickyJournal.day(of: at("2026-11-11T04:00:00+11:00")), "2026-11-11")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 11, 3, 59)), "2026-11-10")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 11, 4, 0)), "2026-11-11")
    }

    func testEngineCasesMidnightAndTheYearTurn() {
        XCTAssertEqual(StickyJournal.day(of: at("2026-11-10T23:59:59+11:00")), "2026-11-10")
        XCTAssertEqual(StickyJournal.day(of: at("2026-11-11T00:00:00+11:00")), "2026-11-10")
        XCTAssertEqual(StickyJournal.day(of: at("2026-11-11T01:00:00+11:00")), "2026-11-10")
        XCTAssertEqual(StickyJournal.day(of: at("2026-12-31T23:30:00+11:00")), "2026-12-31")
        XCTAssertEqual(StickyJournal.day(of: at("2027-01-01T02:00:00+11:00")), "2026-12-31")
        XCTAssertEqual(StickyJournal.day(of: at("2027-01-01T04:00:00+11:00")), "2027-01-01")
    }

    func testEngineCasesTheZoneIsSydneyWhateverTheInstantIsWrittenIn() {
        XCTAssertEqual(StickyJournal.day(of: at("2026-11-10T17:00:00+00:00")), "2026-11-11")
        XCTAssertEqual(StickyJournal.day(of: at("2026-11-10T16:59:59+00:00")), "2026-11-10")
        XCTAssertEqual(StickyJournal.day(of: at("2026-11-10T09:00:00-08:00")), "2026-11-11")
    }

    func testEngineCasesDaylightSavingEnding() {
        // Clocks go back at 03:00 AEDT on Sun 5 Apr 2026, so 02:00 to 03:00 happens twice.
        XCTAssertEqual(StickyJournal.day(of: at("2026-04-05T01:59:00+11:00")), "2026-04-04")
        XCTAssertEqual(StickyJournal.day(of: at("2026-04-05T02:30:00+11:00")), "2026-04-04")
        XCTAssertEqual(StickyJournal.day(of: at("2026-04-05T02:30:00+10:00")), "2026-04-04")
        XCTAssertEqual(StickyJournal.day(of: at("2026-04-05T03:59:00+10:00")), "2026-04-04")
        XCTAssertEqual(StickyJournal.day(of: at("2026-04-05T04:00:00+10:00")), "2026-04-05")
    }

    func testEngineCasesDaylightSavingStarting() {
        // Clocks go forward at 02:00 AEST on Sun 4 Oct 2026, so 02:00 to 03:00 does not happen.
        XCTAssertEqual(StickyJournal.day(of: at("2026-10-04T01:59:00+10:00")), "2026-10-03")
        XCTAssertEqual(StickyJournal.day(of: at("2026-10-04T03:00:00+11:00")), "2026-10-03")
        XCTAssertEqual(StickyJournal.day(of: at("2026-10-04T03:59:00+11:00")), "2026-10-03")
        XCTAssertEqual(StickyJournal.day(of: at("2026-10-04T04:00:00+11:00")), "2026-10-04")
    }

    func testEngineCasesAFileTimestamp() {
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 9, 2, 0)), "2026-11-08")
        XCTAssertEqual(StickyJournal.day(of: sydneyTime(2026, 11, 9, 4, 0)), "2026-11-09")
    }

    func testTwoMigrationsAtOnceMoveItOnce() throws {
        let home = home()
        _ = try legacy(home, "only once", modified: sydneyTime(2026, 11, 9, 12, 0))
        var results: [StickyJournal.Migration?] = [nil, nil]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            let result = try? StickyJournal.migrate(home: home)
            lock.lock()
            results[index] = result
            lock.unlock()
        }
        XCTAssertEqual(results.compactMap { $0 }.filter { $0 == .moved(day: "2026-11-09") }.count, 1)
        XCTAssertEqual(StickyJournal.file(day: "2026-11-09", home: home).read(), "only once")
    }
}
