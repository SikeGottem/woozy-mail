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
    #if os(Windows)
    private func python() throws -> String {
        guard let py = Tool.find("python") ?? Tool.find("python3") else {
            throw MailError("python.exe not found on PATH for Windows StreamingShellTests")
        }
        return py
    }
    #endif

    @Test func outputIsHandedOverAndKept() async throws {
        let pieces = Pieces()
        #if os(Windows)
        let py = try python()
        let result = try await ProcessRunner().stream(py, ["-c", "import sys; sys.stdout.buffer.write(b'hello there\\n')"], timeout: 10) { pieces.add($0) }
        #else
        let result = try await ProcessRunner().stream("/bin/echo", ["hello", "there"], timeout: 10) { pieces.add($0) }
        #endif
        #expect(result.succeeded)
        #expect(result.stdout == "hello there\n")
        #expect(pieces.all == "hello there\n")
    }

    @Test func cancellingStopsTheTool() async throws {
        let started = Date()
        #if os(Windows)
        let py = try python()
        let task = Task { try await ProcessRunner().stream(py, ["-c", "import time; time.sleep(30)"], timeout: 60) { _ in } }
        #else
        let task = Task { try await ProcessRunner().stream("/bin/sleep", ["30"], timeout: 60) { _ in } }
        #endif
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func runningPastItsTimeIsStopped() async throws {
        #if os(Windows)
        let py = try python()
        await #expect(throws: CommandTimedOut.self) { try await ProcessRunner().stream(py, ["-c", "import time; time.sleep(30)"], timeout: 0.3) { _ in } }
        #else
        await #expect(throws: CommandTimedOut.self) { try await ProcessRunner().stream("/bin/sleep", ["30"], timeout: 0.3) { _ in } }
        #endif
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
        #if os(Windows)
        let py = try python()
        let script = "import sys, time; w=sys.stdout.buffer.write; f=sys.stdout.buffer.flush; w(b'\\xf0\\x9f'); f(); time.sleep(0.05); w(b'\\x98\\x80\\xe2\\x80'); f(); time.sleep(0.05); w(b'\\x94ok'); f()"
        let result = try await ProcessRunner().stream(py, ["-c", script], timeout: 10) { pieces.add($0) }
        #else
        let script = #"printf '\360\237'; sleep 0.05; printf '\230\200\342\200'; sleep 0.05; printf '\224ok'"#
        let result = try await ProcessRunner().stream("/bin/sh", ["-c", script], timeout: 10) { pieces.add($0) }
        #endif
        #expect(result.succeeded)
        #expect(result.stdout == "😀—ok")
        #expect(pieces.all == "😀—ok")
        #expect(!pieces.all.contains("\u{FFFD}"))
    }

    @Test func grandchildHoldingPipeOpenDrainsWithinBoundWithoutCrashing() async throws {
        let started = Date()
        let pieces = Pieces()
        let runner = ProcessRunner(killGrace: 0.3, drainGrace: 0.3)
        #if os(Windows)
        let py = try python()
        let result = try await runner.stream(py, ["-c", "import subprocess, sys; sys.stdout.write('ready\\n'); sys.stdout.flush(); subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(5)'], stdout=sys.stdout, stderr=sys.stderr)"], timeout: 10) { pieces.add($0) }
        #else
        let result = try await runner.stream("/bin/sh", ["-c", "echo ready; (sleep 5) &"], timeout: 10) { pieces.add($0) }
        #endif
        #expect(Date().timeIntervalSince(started) < 3)
        #expect(result.succeeded)
        #expect(result.stdout.contains("ready"))
        #expect(pieces.all.contains("ready"))
    }
}
