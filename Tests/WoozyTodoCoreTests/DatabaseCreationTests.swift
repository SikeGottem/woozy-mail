// Tests that the app makes its own database on a new Mac, never touches an existing one, and keeps its layout in step with the engine's.
import XCTest
@testable import WoozyTodoCore

final class DatabaseCreationTests: XCTestCase {
    private func freshFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-create-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testANewMacGetsAWorkingEmptyDatabase() throws {
        // The folder doesn't exist either: nothing has to be set up first.
        let url = try freshFolder().appendingPathComponent("nested/woozy.db")
        let db = TodoDatabase(url: url)
        XCTAssertTrue(try db.createIfMissing())
        let snapshot = try db.loadSnapshot()
        XCTAssertTrue(snapshot.today.isEmpty)
        XCTAssertTrue(snapshot.later.isEmpty)
        // And it takes a task straight away.
        let id = try db.addTask(title: "First task")
        XCTAssertEqual(TestDB.scalar(url, "SELECT title FROM tasks WHERE id = \(id)"), "First task")
    }

    func testAnExistingDatabaseIsLeftExactlyAsItWas() throws {
        let url = try freshFolder().appendingPathComponent("woozy.db")
        let db = TodoDatabase(url: url)
        XCTAssertTrue(try db.createIfMissing())
        _ = try db.addTask(title: "Keep me")
        XCTAssertFalse(try db.createIfMissing(), "a second call makes nothing")
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM tasks"), 1)
    }

    /// The engine is not part of this repo. With WOOZY_TODO_ENGINE naming its folder, the two layouts are compared, apart from who a new
    /// task is assigned to by default, which each side names in its own words.
    func testTheAppsLayoutIsTheEnginesLayout() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOOZY_TODO_ENGINE"], !folder.isEmpty else {
            throw XCTSkip("Set WOOZY_TODO_ENGINE to the engine folder to compare its schema.sql")
        }
        let file = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath).appendingPathComponent("schema.sql")
        let engine = try String(contentsOf: file, encoding: .utf8)
        let layout = { (text: String) in
            text.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "assigned_to TEXT DEFAULT '[a-z]+'", with: "assigned_to TEXT", options: .regularExpression)
        }
        XCTAssertEqual(layout(DatabaseSchema.sql), layout(engine),
                       "the engine's schema.sql and DatabaseSchema.swift must say the same thing")
    }
}
