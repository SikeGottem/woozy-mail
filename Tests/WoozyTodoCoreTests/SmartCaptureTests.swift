// Checks how the on-device model's reading becomes a saved title and date: the parser wins, and no date appears without a date word.
import XCTest
@testable import WoozyTodoCore

final class SmartCaptureTests: XCTestCase {
    // Tue 1 Dec 2026, 9:44 pm Sydney.
    let now = ISO8601DateFormatter().date(from: "2026-12-01T10:44:00Z")!

    func testNoDateWordDropsModelDate() {
        let p = resolveSmartCapture(ModelReading(title: "Buy milk", date: .today), raw: "buy milk", now: now)
        XCTAssertEqual(p, ParsedDue(title: "Buy milk"))
    }

    func testParserDateWinsOverModel() {
        let p = resolveSmartCapture(ModelReading(title: "Email Nadia", date: .inDays(9)), raw: "email nadia by friday", now: now)
        XCTAssertEqual(p.title, "Email Nadia")
        XCTAssertEqual(p.dueDate, "2026-12-04")
    }

    func testModelFillsWhatParserMissed() {
        let p = resolveSmartCapture(ModelReading(title: "Call Kofi", date: .today, time: "15:00"), raw: "call kofi this arvo", now: now)
        XCTAssertEqual(p.dueDate, "2026-12-01")
        XCTAssertEqual(p.dueTime, "15:00")
    }

    func testNextOnlyWhenTyped() {
        let plain = resolveSmartCapture(ModelReading(title: "Ship it", date: .weekday(6, next: true)), raw: "ship it fryday", now: now)
        XCTAssertEqual(plain.dueDate, "2026-12-04")
    }

    func testPastDayMonthRollsToNextYearAndBadTimeDropped() {
        let p = resolveSmartCapture(ModelReading(title: "Renew", date: .dayMonth(day: 3, month: 1, year: nil), time: "25:00"),
                                    raw: "renew on the 3rd of jan pls", now: now)
        XCTAssertEqual(p.dueDate, "2027-01-03")
        XCTAssertNil(p.dueTime)
    }

    func testRunawayOrEmptyTitleFallsBack() {
        let long = resolveSmartCapture(ModelReading(title: String(repeating: "word ", count: 30)), raw: "gym", now: now)
        XCTAssertEqual(long.title, "gym")
        let leftover = resolveSmartCapture(ModelReading(title: "call kofi this arvo", date: .today), raw: "call kofi this arvo", now: now)
        XCTAssertEqual(leftover.title, "Call kofi")
    }
}
