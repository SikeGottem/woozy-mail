// Tests the streaming runner on harmless system tools (echo, sleep): output arrives while the tool runs, cancelling stops it, and its time limit holds.
import Foundation
import Testing
@testable import WoozyMailCore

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

    @Test func launchFailureThrowsWithoutCrashing() async {
        for _ in 0..<3 {
            await #expect(throws: MailError.self) {
                try await ProcessRunner().stream("/nonexistent/woozy-mail-missing-binary", [], timeout: 5) { _ in }
            }
        }
    }

    @Test func utf8DecoderReassemblesSplitMultiByteSequences() {
        let expected = "Hello — café 😀 日本語"
        let bytes = Array(expected.utf8)

        var oneByOne = UTF8StreamDecoder()
        var out1 = ""
        for byte in bytes {
            out1 += oneByOne.decode(Data([byte]))
        }
        out1 += oneByOne.flush()
        #expect(out1 == expected)
        #expect(!out1.contains("\u{FFFD}"))

        var byTwos = UTF8StreamDecoder()
        var out2 = ""
        for index in stride(from: 0, to: bytes.count, by: 2) {
            let end = min(index + 2, bytes.count)
            out2 += byTwos.decode(Data(bytes[index..<end]))
        }
        out2 += byTwos.flush()
        #expect(out2 == expected)
        #expect(!out2.contains("\u{FFFD}"))
    }

    @Test func streamingSplitMultiByteUTF8DecodesCleanly() async throws {
        let pieces = Pieces()
        // Emit 4-byte emoji 😀 (F0 9F 98 80) and 3-byte em-dash — (E2 80 94) split across pipe reads.
        let script = #"printf '\360\237'; sleep 0.05; printf '\230\200\342\200'; sleep 0.05; printf '\224ok'"#
        let result = try await ProcessRunner().stream("/bin/sh", ["-c", script], timeout: 10) { pieces.add($0) }
        #expect(result.succeeded)
        #expect(result.stdout == "😀—ok")
        #expect(pieces.all == "😀—ok")
        #expect(!pieces.all.contains("\u{FFFD}"))
    }

    @Test func grandchildHoldingPipeOpenDrainsWithinBoundWithoutCrashing() async throws {
        let started = Date()
        let pieces = Pieces()
        let runner = ProcessRunner(killGrace: 0.3, drainGrace: 0.3)
        let result = try await runner.stream("/bin/sh", ["-c", "echo ready; (sleep 5) &"], timeout: 10) { pieces.add($0) }
        #expect(Date().timeIntervalSince(started) < 3)
        #expect(result.succeeded)
        #expect(result.stdout.contains("ready"))
        #expect(pieces.all.contains("ready"))
    }
}
