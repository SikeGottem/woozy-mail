// Test helper for the app tests: a consistent copy of .data/woozy-copy.db, or on a Mac without it an empty database from the app's own layout.
import Foundation
import SQLite3
import WoozyTodoCore

enum AppTestDB {
    static let master = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".data/woozy-copy.db")

    /// Writes a copy to `target` through SQLite itself (VACUUM INTO), so a -wal beside the master can't leave it half-written. The master
    /// is only ever opened read-only. With no master, the app's own schema stands in, and each test seeds what it needs.
    static func copy(to target: URL) throws {
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        var source: OpaquePointer?
        guard FileManager.default.fileExists(atPath: master.path),
              sqlite3_open_v2(master.path, &source, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(source)
            try TodoDatabase(url: target).createIfMissing()
            return
        }
        defer { sqlite3_close(source) }
        guard sqlite3_exec(source, "VACUUM INTO '\(target.path)'", nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "AppTestDB", code: 1)
        }
    }
}
