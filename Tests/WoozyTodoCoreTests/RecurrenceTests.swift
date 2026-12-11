// Tests repeating tasks and typo tolerance: shared next-date and duplicate fixtures, "every x" phrases, misspelt date words, and the roll-over writes on a temp database.
import Foundation
import XCTest
@testable import WoozyTodoCore

/// Saturday 7 November 2026, 11:00 in Sydney.
private let saturday = PlanTime.parse("2026-11-07T11:00:00+11:00")!

private func fixture(_ name: String) throws -> [[String: Any]] {
    let url = TestDB.packageRoot.appendingPathComponent("Tests/fixtures/\(name)")
    let data = try Data(contentsOf: url)
    let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    return object?["cases"] as? [[String: Any]] ?? []
}

final class RepeatRuleTests: XCTestCase {
    func testSharedNextOccurrenceCases() throws {
        let cases = try fixture("recurrence-cases.json")
        XCTAssertGreaterThan(cases.count, 20)
        for item in cases {
            let rule = item["rule"] as! String
            let due = item["due"] as? String
            let expected = item["next"] as? String
            let got = RepeatRule(stored: rule, anchor: due)?.next(afterDue: due, today: item["today"] as! String)
            XCTAssertEqual(got, expected, "\(rule) due \(due ?? "none") today \(item["today"]!)")
        }
    }

    func testCanonicalRoundTripAndWords() {
        let rules: [(String, String)] = [
            ("daily", "every day"), ("every_2_days", "every other day"), ("every_3_days", "every 3 days"), ("weekdays", "every weekday"),
            ("weekly_mon", "every Monday"), ("weekly_mon_thu", "every Mon and Thu"), ("weekly_mon_wed_fri", "every Mon, Wed and Fri"),
            ("every_2_weeks_sat", "every other Saturday"), ("every_3_weeks_sat", "every 3 weeks on Sat"),
            ("monthly_15", "monthly on the 15th"), ("monthly_1", "monthly on the 1st"), ("monthly_last", "monthly on the last day"),
            ("every_3_months_22", "every 3 months on the 22nd"), ("yearly_11_07", "every year on 7 Nov"),
        ]
        for (stored, words) in rules {
            let rule = RepeatRule(stored: stored)
            XCTAssertEqual(rule?.stored, stored)
            XCTAssertEqual(rule?.words, words)
        }
        XCTAssertEqual(RepeatRule(stored: "weekly_thu_mon")?.stored, "weekly_mon_thu")
        XCTAssertNil(RepeatRule(stored: ""))
        XCTAssertNil(RepeatRule(stored: nil))
        XCTAssertEqual(CivilDate("2026-11-07")?.weekday, 7)
        XCTAssertEqual(CivilDate("2026-11-09")?.weekday, 2)
    }

    func testSharedDuplicateCases() throws {
        for item in try fixture("duplicate-cases.json") {
            let a = item["a"] as! String, b = item["b"] as! String
            XCTAssertEqual(titlesAreNearDuplicates(a, b), item["duplicate"] as! Bool, "\(a) / \(b)")
        }
    }
}

final class RepeatParserTests: XCTestCase {
    private func assertRepeat(_ text: String, _ title: String, _ rule: String, first: String, time: String? = nil, line: UInt = #line) {
        XCTAssertEqual(parseDueText(text, now: saturday), ParsedDue(title: title, dueDate: first, dueTime: time, recurring: rule), text, line: line)
    }

    private func assertPlain(_ text: String, line: UInt = #line) {
        XCTAssertEqual(parseDueText(text, now: saturday), ParsedDue(title: text), text, line: line)
    }

    func testEveryDay() {
        assertRepeat("gym every day", "gym", "daily", first: "2026-11-07")
        assertRepeat("stretch daily", "stretch", "daily", first: "2026-11-07")
        assertRepeat("journal everyday", "journal", "daily", first: "2026-11-07")
        assertRepeat("journal every night", "journal", "daily", first: "2026-11-07")
        assertRepeat("duolingo every single day", "duolingo", "daily", first: "2026-11-07")
        assertRepeat("take vitamins every day at 8am", "take vitamins", "daily", first: "2026-11-07", time: "08:00")
        assertRepeat("every day gym", "gym", "daily", first: "2026-11-07")
        assertRepeat("check emails every weekday", "check emails", "weekdays", first: "2026-11-09")
        assertRepeat("check emails on weekdays", "check emails", "weekdays", first: "2026-11-09")
        assertRepeat("water plants every other day", "water plants", "every_2_days", first: "2026-11-07")
        assertRepeat("water plants every 3 days", "water plants", "every_3_days", first: "2026-11-07")
    }

    func testWeeks() {
        assertRepeat("call mum every sunday", "call mum", "weekly_sun", first: "2026-11-08")
        assertRepeat("call mum every sunday at 5pm", "call mum", "weekly_sun", first: "2026-11-08", time: "17:00")
        assertRepeat("bins every mon", "bins", "weekly_mon", first: "2026-11-09")
        assertRepeat("gym every mon and thu", "gym", "weekly_mon_thu", first: "2026-11-09")
        assertRepeat("gym every mon, wed and fri", "gym", "weekly_mon_wed_fri", first: "2026-11-09")
        assertRepeat("gym every mon/wed/fri", "gym", "weekly_mon_wed_fri", first: "2026-11-09")
        assertRepeat("tutoring mondays", "tutoring", "weekly_mon", first: "2026-11-09")
        assertRepeat("tutoring on mondays and thursdays", "tutoring", "weekly_mon_thu", first: "2026-11-09")
        assertRepeat("groceries every saturday", "groceries", "weekly_sat", first: "2026-11-07")
        assertRepeat("review week weekly", "review week", "weekly_sat", first: "2026-11-07")
        assertRepeat("review week every week", "review week", "weekly_sat", first: "2026-11-07")
        assertRepeat("standup weekly on mon", "standup", "weekly_mon", first: "2026-11-09")
        assertRepeat("pay rent fortnightly", "pay rent", "every_2_weeks_sat", first: "2026-11-07")
        assertRepeat("pay rent every other friday", "pay rent", "every_2_weeks_fri", first: "2026-11-13")
        assertRepeat("haircut every 6 weeks", "haircut", "every_6_weeks_sat", first: "2026-11-07")
        assertRepeat("kelp posts every week starting monday", "kelp posts", "weekly_mon", first: "2026-11-09")
        assertRepeat("basketball every week from 15 nov at 6pm", "basketball", "weekly_sun", first: "2026-11-15", time: "18:00")
        assertRepeat("at 7pm every tuesday team call", "team call", "weekly_tue", first: "2026-11-10", time: "19:00")
    }

    func testMonthsAndYears() {
        assertRepeat("pay phone bill monthly", "pay phone bill", "monthly_7", first: "2026-11-07")
        assertRepeat("pay rent every month on the 15th", "pay rent", "monthly_15", first: "2026-11-15")
        assertRepeat("pay rent monthly on the 1st", "pay rent", "monthly_1", first: "2026-12-01")
        assertRepeat("invoice every 30th", "invoice", "monthly_30", first: "2026-11-30")
        assertRepeat("invoice on the 1st of every month", "invoice", "monthly_1", first: "2026-12-01")
        assertRepeat("invoice every month on the last day", "invoice", "monthly_last", first: "2026-11-30")
        assertRepeat("backup photos every 3 months", "backup photos", "every_3_months_7", first: "2026-11-07")
        assertRepeat("renew domain yearly", "renew domain", "yearly_11_07", first: "2026-11-07")
        assertRepeat("renew domain every year", "renew domain", "yearly_11_07", first: "2026-11-07")
    }

    func testTypos() {
        assertRepeat("gym evry monday", "gym", "weekly_mon", first: "2026-11-09")
        assertRepeat("gym eveyr mondya", "gym", "weekly_mon", first: "2026-11-09")
        assertRepeat("call mum evrey sundy", "call mum", "weekly_sun", first: "2026-11-08")
        assertRepeat("tutoring every thrusday", "tutoring", "weekly_thu", first: "2026-11-12")
        assertRepeat("tutoring every wensday", "tutoring", "weekly_wed", first: "2026-11-11")
        assertRepeat("stretch dialy", "stretch", "daily", first: "2026-11-07")
        assertRepeat("report weekyl", "report", "weekly_sat", first: "2026-11-07")
        assertRepeat("pay bill montly", "pay bill", "monthly_7", first: "2026-11-07")
        XCTAssertEqual(parseDueText("essay satuday", now: saturday), ParsedDue(title: "essay", dueDate: "2026-11-07"))
        XCTAssertEqual(parseDueText("essay tomorow", now: saturday), ParsedDue(title: "essay", dueDate: "2026-11-08"))
        XCTAssertEqual(parseDueText("essay tommorrow", now: saturday), ParsedDue(title: "essay", dueDate: "2026-11-08"))
        XCTAssertEqual(parseDueText("essay tuseday", now: saturday), ParsedDue(title: "essay", dueDate: "2026-11-10"))
        XCTAssertEqual(parseDueText("essay fridy", now: saturday), ParsedDue(title: "essay", dueDate: "2026-11-13"))
        XCTAssertEqual(parseDueText("essay toady", now: saturday), ParsedDue(title: "essay", dueDate: "2026-11-07"))
        XCTAssertEqual(parseDueText("essay 8 novmber", now: saturday), ParsedDue(title: "essay", dueDate: "2026-11-08"))
    }

    func testRealWordsStayAsTyped() {
        assertPlain("best essay ever")
        assertPlain("it was very good")
        assertPlain("write weekly report")
        assertPlain("daily standup notes")
        assertPlain("monthly review deck")
        assertPlain("annual report")
        assertPlain("nearly done")
        assertPlain("watch the match")
        assertPlain("case of the mondays")
        assertPlain("every now and then")
        assertPlain("meet everyone")
        assertPlain("call mother")
        assertPlain("buy money box")
        assertPlain("every")
        assertPlain("gym every")
    }

    func testRepeatWithAnotherDateIsUnsure() {
        assertPlain("gym every monday fri")
    }
}

final class RepeatWriteTests: CopyTestCase {
    private func task(_ id: Int64) -> [String?] {
        TestDB.query(url, "SELECT title, status, due_date, due_time, recurring, section FROM tasks WHERE id = \(id)").first ?? []
    }

    private func successor(of id: Int64) -> Int64? {
        let note = TestDB.scalar(url, "SELECT note FROM task_logs WHERE task_id = \(id) AND action = 'recurred' ORDER BY id DESC LIMIT 1")
        return note.flatMap { $0.split(separator: "#").dropFirst().first?.prefix(while: \.isNumber) }.flatMap { Int64($0) }
    }

    func testAddStoresRuleAndCompleteRollsOverOnce() throws {
        let id = try db.addTask(title: "gym", dueDate: "2026-11-09", dueTime: "07:00", recurring: "weekly_mon_thu")
        XCTAssertEqual(task(id)[4], "weekly_mon_thu")
        _ = try db.complete(taskID: id, now: PlanTime.parse("2026-11-09T09:00:00+11:00")!)
        let next = try XCTUnwrap(successor(of: id))
        XCTAssertEqual(task(next), ["gym", "todo", "2026-11-12", "07:00", "weekly_mon_thu", "this_week"])
        XCTAssertEqual(logs(for: next).first?[0], "created")
        XCTAssertEqual(logs(for: next).first?[3], "Next repeat of #\(id).")
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM tasks WHERE title = 'gym'"), 2)
    }

    func testUndoSkipsTheUntouchedSuccessor() throws {
        let id = try db.addTask(title: "gym", dueDate: "2026-11-07", recurring: "daily")
        let prior = try db.complete(taskID: id, now: saturday)
        let next = try XCTUnwrap(successor(of: id))
        try db.undoComplete(taskID: id, restoringStatus: prior)
        XCTAssertEqual(task(id)[1], "todo")
        XCTAssertEqual(task(next)[1], "skipped")
        XCTAssertEqual(TestDB.scalar(url, "SELECT action FROM task_logs WHERE task_id = \(id) ORDER BY id DESC LIMIT 1"), "recurrence_undone")
        // Done again: a fresh successor, not the skipped one.
        _ = try db.complete(taskID: id, now: saturday)
        let again = try XCTUnwrap(successor(of: id))
        XCTAssertNotEqual(again, next)
        XCTAssertEqual(task(again)[1], "todo")
    }

    func testExistingOpenRepeatIsReusedNotDuplicated() throws {
        let id = try db.addTask(title: "bins", dueDate: "2026-11-09", recurring: "weekly_mon")
        TestDB.exec(url, "INSERT INTO tasks (title, status, due_date, recurring, section) VALUES ('Bins', 'todo', '2026-11-16', 'weekly_mon', 'this_week')")
        _ = try db.complete(taskID: id, now: saturday)
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM tasks WHERE lower(title) = 'bins' AND status = 'todo'"), 1)
        XCTAssertNotNil(successor(of: id))
    }

    func testRollOverDeduplicatesPerProjectAndPreservesSortOrder() throws {
        TestDB.exec(url, """
        INSERT INTO projects (id, name, status) VALUES (901, 'Alpha', 'active'), (902, 'Beta', 'active');
        INSERT INTO tasks (title, project_id, status, due_date, recurring, section, sort_order)
        VALUES ('Weekly sync', 901, 'todo', '2026-11-09', 'weekly_mon', 'this_week', 42),
               ('Weekly sync', 902, 'todo', '2026-11-16', 'weekly_mon', 'this_week', 7);
        """)
        let alphaID = try XCTUnwrap(TestDB.scalar(url, "SELECT id FROM tasks WHERE project_id = 901 AND title = 'Weekly sync'").flatMap(Int64.init))
        _ = try db.complete(taskID: alphaID, now: saturday)
        // Project 902's open "Weekly sync" must NOT suppress Project 901's rollover, and sort_order 42 must carry over.
        let next = try XCTUnwrap(successor(of: alphaID))
        let row = TestDB.query(url, "SELECT project_id, sort_order, due_date FROM tasks WHERE id = \(next)").first
        XCTAssertEqual(row, ["901", "42", "2026-11-16"])
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM tasks WHERE title = 'Weekly sync' AND status = 'todo'"), 2)
    }

    func testPlainTaskDoesNotRollOver() throws {
        let id = try db.addTask(title: "one off thing", dueDate: "2026-11-09")
        _ = try db.complete(taskID: id, now: saturday)
        XCTAssertNil(successor(of: id))
    }

    func testNearDuplicateIsRefused() throws {
        _ = try db.addTask(title: "respond to maren")
        XCTAssertThrowsError(try db.addTask(title: "respond to marren")) { error in
            guard case TodoError.duplicateOpenTask = error else { return XCTFail("\(error)") }
        }
        XCTAssertNoThrow(try db.addTask(title: "respond to nadia"))
    }
}

final class LivePillTests: XCTestCase {
    func testWorkingTaskShowsTimerAndRing() {
        let now = Date()
        let working = TodoTask(id: 1, title: "kofi form", section: "today", status: "in_progress", startedAt: now.addingTimeInterval(-24 * 60))
        let other = TodoTask(id: 2, title: "prospectus", section: "today", status: "todo")
        let content = merge(PanelSnapshot(today: [working, other], doneToday: 3, openTaskIDs: [1, 2]), .absent(.noFile), now: now)
        // Live only with a known wake before the start.
        let line = pillLine(content: content, load: .loaded, confirmation: nil, draft: "", now: now, liveFloor: .distantPast)
        XCTAssertEqual(line?.title, "kofi form")
        XCTAssertEqual(line?.trailing, "24m")
        XCTAssertNotNil(line?.workingSince)
        XCTAssertEqual(line?.progress, PillProgress(done: 3, total: 5))
    }

    func testOldStartIsNotShownAsLiveWork() {
        let now = Date()
        let stale = TodoTask(id: 1, title: "vegas", section: "today", status: "in_progress", startedAt: now.addingTimeInterval(-26 * 3600))
        let content = merge(PanelSnapshot(today: [stale], openTaskIDs: [1]), .absent(.noFile), now: now)
        let line = pillLine(content: content, load: .loaded, confirmation: nil, draft: "", now: now)
        XCTAssertNil(line?.workingSince)
        XCTAssertNil(line?.trailing)
        XCTAssertEqual(line?.progress, PillProgress(done: 0, total: 1))
    }

    func testElapsedWords() {
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(elapsedWords(since: start, now: start.addingTimeInterval(30)), "0m")
        XCTAssertEqual(elapsedWords(since: start, now: start.addingTimeInterval(9 * 60)), "9m")
        XCTAssertEqual(elapsedWords(since: start, now: start.addingTimeInterval(65 * 60)), "1h 05m")
    }
}

final class RepeatRowLabelTests: XCTestCase {
    func testRowShowsItsRepeat() {
        let now = PlanTime.parse("2026-11-07T11:00:00+11:00")!
        let gym = TodoTask(id: 1, title: "gym", section: "today", status: "todo", dueDate: "2026-11-07", recurring: "weekly_sat")
        let content = merge(PanelSnapshot(today: [gym], openTaskIDs: [1]), .absent(.noFile), now: now)
        XCTAssertEqual(content.today.first?.dueLine, "Due today · repeats every Saturday")
    }
}
