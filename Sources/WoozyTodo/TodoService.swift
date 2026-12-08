// Runs every SQLite call on a private serial queue so the main thread never waits on them.
import Foundation
import WoozyTodoCore

final class TodoService: @unchecked Sendable {
    let database: TodoDatabase
    private let queue = DispatchQueue(label: "woozy-todo.database", qos: .userInitiated)

    init(database: TodoDatabase) { self.database = database }

    func perform<T: Sendable>(_ work: @escaping @Sendable (TodoDatabase) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try work(self.database)) } catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// Blocks the caller until queued work has finished and `work` has run. For applicationWillTerminate only.
    func performBlocking(_ work: @escaping @Sendable (TodoDatabase) -> Void) {
        queue.sync { work(self.database) }
    }

    func fingerprint() async -> String {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.database.fingerprint()) }
        }
    }
}
