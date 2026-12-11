// Tests cross-platform path helpers, default engine discovery, and portable file-identity lookups in WoozyTodoCore.
import Foundation
import XCTest
@testable import WoozyTodoCore

final class PlatformPortabilityTests: XCTestCase {
    func testHomeDirectoryAndTildeExpansion() {
        let home = TodoPlatformPaths.homeDirectory()
        XCTAssertFalse(home.isEmpty)
        XCTAssertEqual(TodoPlatformPaths.expandTilde("~", homeDirectory: "/tmp/woozy-user"), "/tmp/woozy-user")
        XCTAssertEqual(TodoPlatformPaths.expandTilde("~/notes/today.md", homeDirectory: "/tmp/woozy-user").replacingOccurrences(of: "\\", with: "/"), "/tmp/woozy-user/notes/today.md")
        XCTAssertEqual(TodoPlatformPaths.expandTilde("/var/data/file.db", homeDirectory: "/tmp/woozy-user"), "/var/data/file.db")
    }

    func testJoiningAndSamePath() {
        let joined = TodoPlatformPaths.joining("/tmp/woozy-home", ".openclaw", "workspace", "woozy.db")
        XCTAssertEqual(joined.replacingOccurrences(of: "\\", with: "/"), "/tmp/woozy-home/.openclaw/workspace/woozy.db")
        XCTAssertTrue(TodoPlatformPaths.samePath("/tmp/woozy-a/../woozy-b/db.sqlite", "/tmp/woozy-b/db.sqlite"))
        XCTAssertFalse(TodoPlatformPaths.samePath("/tmp/woozy-a/db.sqlite", "/tmp/woozy-b/db.sqlite"))
    }

    func testNativePathAndFileIndexTrackAtomicReplacement() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-portability-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("probe.txt")
        let native = TodoPlatformPaths.nativePath(for: file)
        XCTAssertFalse(native.isEmpty)
        XCTAssertNil(TodoPlatformPaths.fileIndex(atPath: native))

        let sticky = StickyFile(url: file)
        try sticky.write("first")
        let firstIndex = try XCTUnwrap(TodoPlatformPaths.fileIndex(atPath: native))
        XCTAssertNotEqual(firstIndex, 0)

        try sticky.write("second")
        let secondIndex = try XCTUnwrap(TodoPlatformPaths.fileIndex(atPath: native))
        XCTAssertNotEqual(firstIndex, secondIndex, "atomic replace must produce a distinct file identifier")
    }

    func testDefaultPythonAndDefaultWoozyctlRespectEnvironment() {
        #if !os(Windows)
        XCTAssertEqual(EngineCommands.defaultPython(), "/usr/bin/python3")
        #else
        XCTAssertFalse(EngineCommands.defaultPython().isEmpty)
        #endif
        let custom = EngineCommands.defaultWoozyctl(environment: ["WOOZY_TODO_ENGINE": "/tmp/custom-engine"])
        XCTAssertEqual(custom.replacingOccurrences(of: "\\", with: "/"), "/tmp/custom-engine/woozyctl")
    }
}
