// Tests the rule for making a database without being asked: only at the default path, and only where the engine has never run.
import XCTest
@testable import WoozyTodoCore

final class ImplicitCreationTests: XCTestCase {
    private let home = "/tmp/someone"

    private func may(_ environment: [String: String], existing: Set<String> = []) -> Bool {
        TodoDatabase.mayCreateImplicitly(environment: environment, homeDirectory: home, fileExists: { existing.contains($0) })
    }

    func testANewMacMayMakeOne() {
        XCTAssertTrue(may([:]))
    }

    func testNeverOnceTheEngineHasRunHere() {
        // His Mac: the engine has written state.json, so a missing database is another tool putting it back.
        let statePath = TodoPlatformPaths.joining(home, ".woozy-todo", "state.json")
        XCTAssertFalse(may([:], existing: [statePath]))
    }

    func testNeverWithAnExplicitDatabase() {
        XCTAssertFalse(may(["WOOZY_TODO_DB": "/tmp/x.db"]))
        XCTAssertFalse(may(["WOOZY_TODO_DB": "\(home)/.openclaw/workspace/woozy.db"]), "set at all means asked for, as in the engine")
        XCTAssertTrue(may(["WOOZY_TODO_DB": ""]), "an empty value is not set")
    }

    func testTheHomeOverrideIsWhereItLooks() {
        let overrideState = TodoPlatformPaths.joining("/tmp/h", "state.json")
        let defaultState = TodoPlatformPaths.joining(home, ".woozy-todo", "state.json")
        XCTAssertFalse(may(["WOOZY_TODO_HOME": "/tmp/h"], existing: [overrideState]))
        XCTAssertTrue(may(["WOOZY_TODO_HOME": "/tmp/h"], existing: [defaultState]))
    }
}
