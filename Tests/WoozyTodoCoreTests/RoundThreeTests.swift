// Tests the round-3 rules with no window: question sections, suggestion age, footers, the Due column, word cuts, repeated reasons, and the single-instance lock.
import Foundation
import XCTest
@testable import WoozyTodoCore

private let clock = PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: false)

private func date(_ day: Int, _ hour: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TodoDatabase.timeZone
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
}

private func plan(_ fields: String = "", generated: String = "2026-11-04T12:00:00+11:00") throws -> Plan {
    let extra = fields.isEmpty ? "" : ", \(fields)"
    return try Plan.decode(Data(#"{"schema_version":1,"generated_at":"\#(generated)","calendar_known":true\#(extra)}"#.utf8))
}

private func question(_ id: Int64) -> Suggestion {
    Suggestion(id: id, title: "Is it still yours?", origin: "Your list proposal", isMaybe: false, priority: 50, reason: "Evidence", isQuestion: true)
}

private func real(_ id: Int64) -> Suggestion {
    Suggestion(id: id, title: "Reply to Alex", origin: "Email from Alex Example", isMaybe: false, priority: 50, reason: "Can you confirm?")
}

final class QuestionSectionTests: CopyTestCase {
    private let now = date(4, 12)

    func testOnlyQuestionsMeansNothingHasComeFromChatsOrEmail() {
        let content = merge(PanelSnapshot(suggestions: [question(1), question(2)]), .absent(.noFile), now: now, clock: clock)
        XCTAssertTrue(content.suggestionsAreAllQuestions)
        XCTAssertFalse(merge(PanelSnapshot(suggestions: [question(1), real(2)]), .absent(.noFile), now: now, clock: clock).suggestionsAreAllQuestions)
        XCTAssertFalse(merge(PanelSnapshot(), .absent(.noFile), now: now, clock: clock).suggestionsAreAllQuestions, "no rows at all aren't questions")
    }

    func testARealSuggestionPastTheLimitStillCounts() {
        let labels = #"{"question":true}"#
        for index in 0..<5 { TestDB.insertSuggestion(url, title: "Question \(index)", priority: 90, labels: labels) }
        TestDB.insertSuggestion(url, title: "A real one", priority: 10)
        let snapshot = try! db.loadSnapshot(now: now)
        XCTAssertEqual(snapshot.suggestions.count, 5)
        XCTAssertTrue(snapshot.suggestions.allSatisfy(\.isQuestion))
        XCTAssertTrue(snapshot.hiddenSuggestionIsReal)
        XCTAssertFalse(merge(snapshot, .absent(.noFile), now: now, clock: clock).suggestionsAreAllQuestions, "five questions don't speak for the sixth row")
    }

    func testThePillSaysToDecideAndNotSuggestions() {
        let task = TodoTask(id: 1, title: "T", section: "today", status: "todo")
        let asked = merge(PanelSnapshot(today: [task], suggestions: [question(1), question(2)]), .absent(.noFile), now: now, clock: clock)
        XCTAssertEqual(pillLine(content: asked, load: .loaded, confirmation: nil, draft: "", now: now)?.trailing, "2 to decide")
        let told = merge(PanelSnapshot(today: [task], suggestions: [real(1)]), .absent(.noFile), now: now, clock: clock)
        XCTAssertEqual(pillLine(content: told, load: .loaded, confirmation: nil, draft: "", now: now)?.trailing, "1 suggestion")
    }
}

final class SuggestionAgeTests: CopyTestCase {
    private let now = date(30, 12)

    func testAgeOnlyPastTwoDaysAndOnlyFromARealDate() {
        XCTAssertEqual(originLine("Email from Alex Example", occurredAt: date(4, 12), now: now), "Email from Alex Example, 26 days ago")
        XCTAssertEqual(originLine("Claude chat", occurredAt: now.addingTimeInterval(-47 * 3600), now: now), "Claude chat")
        XCTAssertEqual(originLine("Claude chat", occurredAt: now.addingTimeInterval(3600), now: now), "Claude chat", "a date ahead of the clock says nothing")
        XCTAssertEqual(originLine("Claude chat", occurredAt: nil, now: now), "Claude chat")
    }

    func testBothDateShapesAreReadAndRubbishIsNoDate() {
        XCTAssertEqual(TodoDatabase.occurredDate("2026-11-03T00:00:00+11:00"), date(3, 0))
        XCTAssertEqual(TodoDatabase.occurredDate("2026-11-03 01:00:00"), date(3, 12), "datetime('now') is UTC")
        XCTAssertNil(TodoDatabase.occurredDate("last Tuesday"))
        XCTAssertNil(TodoDatabase.occurredDate(""))
        XCTAssertNil(TodoDatabase.occurredDate(nil))
    }

    func testTheSnapshotCarriesIt() throws {
        TestDB.insertSuggestion(url, title: "Old one")
        let suggestion = try XCTUnwrap(try db.loadSnapshot(now: now).suggestions.first { $0.title == "Old one" })
        XCTAssertEqual(suggestion.occurredAt, TodoDatabase.occurredDate("2026-11-02T09:00:00Z"))
    }
}

final class CalmWordsTests: XCTestCase {
    private let now = date(4, 12)

    func testAnOldPlanLeavesItsFaultToTheHeaderAndNoPathInTheFooter() throws {
        let aged = try plan(generated: "2026-11-04T11:40:00+11:00")
        let content = merge(PanelSnapshot(), .aged(aged, generatedAt: aged.generatedAt!), now: now, clock: clock)
        XCTAssertNil(content.planStatus)
        XCTAssertEqual(content.nextUp?.line2, "Calendar last checked 20 min ago")
        for reason in [AbsentReason.noFile, .unreadable, .newerSchema, .otherDatabase] {
            XCTAssertFalse((merge(PanelSnapshot(), .absent(reason), now: now, clock: clock).planStatus ?? "").contains("/"), "no path in any footer")
        }
    }

    func testAnEngineWithNoIntakeReportIsNamedAndOneWithItIsNot() throws {
        let missing = merge(PanelSnapshot(), .live(try plan()), now: now, clock: clock)
        XCTAssertEqual(missing.intakeStatus, ["Chat and email status unknown: background helper is out of date."])
        XCTAssertFalse(missing.intakeStale, "not stale: nothing is known about it")
        let onlySources = #""sources":{"intake":{"last_run":"2026-11-04T11:00:00+11:00","last_ok":"2026-11-04T11:00:00+11:00","ok":true}}"#
        XCTAssertEqual(merge(PanelSnapshot(), .live(try plan(onlySources)), now: now, clock: clock).intakeStatus, [], "sources.intake is the same report")
    }

    func testAppWrittenWordsUseATypographicApostrophe() {
        for reason in [AbsentReason.noFile, .unreadable, .newerSchema, .otherDatabase] {
            XCTAssertFalse((merge(PanelSnapshot(), .absent(reason), now: now, clock: clock).planStatus ?? "").contains("'"))
        }
        XCTAssertFalse(pillLine(content: PanelContent(), load: .unreadable, confirmation: nil, draft: "")?.title.contains("'") ?? true)
        XCTAssertFalse((githubStatusLine(lastChecked: nil, now: now) ?? "'").contains("'"))
    }

    func testUserDataKeepsItsOwnWhenStored() {
        let task = TodoTask(id: 1, title: "Open the Builder's reply", section: "today", status: "todo")
        let snapshot = PanelSnapshot(today: [task])
        XCTAssertEqual(merge(snapshot, .absent(.noFile), now: now, clock: clock).today.first?.task.title, "Open the Builder\u{2019}s reply", "curled only as it's printed")
        XCTAssertEqual(snapshot.today.first?.title, "Open the Builder's reply")
    }

    func testToConfirmAsksAndClaimsNoLateness() throws {
        let fields = #""to_confirm":[{"kind":"stale_deadline","deadline_id":17,"title":"BLDG1012 A2","due_date":"2026-08-07","text":"x"}]"#
        let detail = try XCTUnwrap(merge(PanelSnapshot(), .live(try plan(fields)), now: now, clock: clock).toConfirm.first?.detail)
        XCTAssertEqual(detail, "Due 7 Aug. Did you hand it in?")
        for word in ["late", "missed", "overdue"] { XCTAssertFalse(detail.lowercased().contains(word)) }
    }

    func testAStatusItemAtZeroIsTheIconAlone() {
        XCTAssertEqual(statusItemTitle(count: 0), "")
        XCTAssertEqual(statusItemTitle(count: 3), " 3")
    }
}

final class WordCutTests: XCTestCase {
    private func cut(_ text: String, _ width: Int) -> String { fitWords(text, width: CGFloat(width)) { CGFloat($0.count) } }

    func testACutStepsBackPastWeakWordsAndBareNumbers() {
        XCTAssertEqual(cut("Open the reply and confirm the rest of it", 18), "Open the reply\u{2026}")
        XCTAssertEqual(cut("Release the wheel 5 times from its spot", 19), "Release the wheel\u{2026}")
        XCTAssertEqual(cut("Print it to the tower and more", 16), "Print it\u{2026}")
        XCTAssertEqual(cut("Open the Builder's 29 Oct reply and confirm", 22), "Open the Builder's\u{2026}")
    }

    func testItKeepsAtLeastTheFirstWordAndLeavesWhatFitsAlone() {
        XCTAssertEqual(cut("The rest of everything goes here", 8), "The\u{2026}")
        XCTAssertEqual(cut("Short and to", 20), "Short and to", "only a cut steps back")
    }

    func testAPillTitleStepsBackToo() {
        XCTAssertEqual(fitPillTitle("Open the Builder's reply and confirm it", width: 30) { CGFloat($0.count) }, "Open the Builder's reply\u{2026}")
    }

    func testTheAmberCardsTitleIsAboutFortyCharactersBetweenWords() {
        let short = cardTitle("Release the DSGN2401 wheel 5 times from its self-start spot and time each run")
        XCTAssertEqual(short, "Release the DSGN2401 wheel 5 times\u{2026}")
        XCTAssertLessThanOrEqual(short.count, 40)
        XCTAssertEqual(cardTitle("Acme invoice"), "Acme invoice")
    }
}

final class RepeatedReasonTests: XCTestCase {
    func testAReasonThatOnlySaysTheTitleAgainIsCaught() {
        XCTAssertTrue(reasonRepeatsTitle("Waiting for Maren Whitfield to send the promised work introduction by email.", title: "Watch for Maren Whitfield work-introduction email"))
    }

    func testAReasonThatAddsWhoOrWhenStays() {
        XCTAssertFalse(reasonRepeatsTitle("Blocked until Jordan accepts the final Acme launch and handoff milestone.", title: "Invoice Acme final $2500 after delivery acceptance"))
        XCTAssertFalse(reasonRepeatsTitle("Waiting on Sam to fix the login after the audit on Friday", title: "Fix the login"))
        XCTAssertFalse(reasonRepeatsTitle("", title: "Fix the login"))
    }
}

final class DueColumnTests: XCTestCase {
    func testFutureRowsSayInAndPastOnesDoNot() {
        XCTAssertEqual(DueRow(id: "task:1", title: "T", days: 3).countdown, "in 3 days")
        XCTAssertEqual(DueRow(id: "deadline:1", title: "T", days: -2).countdown, "2 days ago")
        XCTAssertEqual(DueRow(id: "task:1", title: "T", days: 1).countdown, "Tomorrow")
    }
}

final class InstanceLockTests: XCTestCase {
    private var folder: URL!
    private let database = URL(fileURLWithPath: "/tmp/woozy-lock-test.db")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testASecondCopyOnTheSameDataIsTurnedAwayUntilTheFirstLetsGo() {
        let first = InstanceLock(database: database, domain: "standard", directory: folder)
        let second = InstanceLock(database: database, domain: "standard", directory: folder)
        XCTAssertTrue(first.acquire())
        XCTAssertFalse(second.acquire())
        XCTAssertTrue(first.acquire(), "asking again doesn't lose it")
        first.release()
        XCTAssertTrue(second.acquire())
    }

    func testItsOwnDatabaseOrDomainIsExempt() {
        let first = InstanceLock(database: database, domain: "standard", directory: folder)
        XCTAssertTrue(first.acquire())
        XCTAssertTrue(InstanceLock(database: URL(fileURLWithPath: "/tmp/other.db"), domain: "standard", directory: folder).acquire())
        XCTAssertTrue(InstanceLock(database: database, domain: "com.woozy.todo-panel.test", directory: folder).acquire())
    }

    func testAnUnusableFolderDoesNotStopThePanel() {
        XCTAssertTrue(InstanceLock(database: database, domain: "standard", directory: URL(fileURLWithPath: "/nonexistent/folder")).acquire())
    }
}
