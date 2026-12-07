// Tests the streaming runner on harmless system tools (echo, sleep): output arrives while the tool runs, cancelling stops it, and its time limit holds.
import Foundation
import Testing
import WoozyMailCore

private final class Pieces: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func add(_ piece: String) { lock.withLock { text += piece } }
    var all: String { lock.withLock { text } }
}

@Suite("Streaming runner")
struct StreamingShellTests {
    @Test func outputIsHandedOverAndKept() async throws {
        let pieces = Pieces()
        let result = try await ProcessRunner().stream("/bin/echo", ["hello", "there"], timeout: 10) { pieces.add($0) }
        #expect(result.succeeded)
        #expect(result.stdout == "hello there\n")
        #expect(pieces.all == "hello there\n")
    }

    @Test func cancellingStopsTheTool() async throws {
        let started = Date()
        let task = Task { try await ProcessRunner().stream("/bin/sleep", ["30"], timeout: 60) { _ in } }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func runningPastItsTimeIsStopped() async throws {
        await #expect(throws: CommandTimedOut.self) { try await ProcessRunner().stream("/bin/sleep", ["30"], timeout: 0.3) { _ in } }
    }
}
