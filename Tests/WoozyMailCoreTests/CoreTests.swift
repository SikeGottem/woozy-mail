// Checks the shared types: thread keys, reply state, Sydney day strings and the process runner.
import Foundation
import Testing
@testable import WoozyMailCore

@Test func threadKeyAndReplyState() {
    let them = MailMessage(id: "m1", threadID: "t1", from: MailAddress(name: "Nadia", email: "s@example.com"), subject: "Posts", date: Date(timeIntervalSince1970: 10), bodyText: "hi")
    let me = MailMessage(id: "m2", threadID: "t1", from: MailAddress(email: "me@example.com"), subject: "Re: Posts", date: Date(timeIntervalSince1970: 20), bodyText: "ok", isFromMe: true)
    var thread = MailThread(id: "t1", accountID: "me@example.com", subject: "Posts", messages: [them])
    #expect(thread.key == "me@example.com/t1")
    #expect(!thread.isReplied)
    thread.messages.append(me)
    #expect(thread.isReplied)
    #expect(thread.lastIncoming?.id == "m1")
}

@Test func sydneyDayString() {
    // 2026-11-26 13:30 UTC is already 27 Nov in Sydney (UTC+11).
    let date = ISO8601DateFormatter().date(from: "2026-11-26T13:30:00Z")!
    #expect(LocalTime.dayString(date) == "2026-11-27")
    #expect(LocalTime.date(fromDay: "2026-11-27").map(LocalTime.dayString) == "2026-11-27")
}

@Test func runnerPassesArgumentsWithoutAShell() async throws {
    let result = try await ProcessRunner().run("/bin/echo", ["$(whoami); rm -rf x"])
    #expect(result.succeeded)
    #expect(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "$(whoami); rm -rf x")
}

@Test func runnerFeedsStdin() async throws {
    let result = try await ProcessRunner().run("/bin/cat", [], stdin: "hello")
    #expect(result.stdout == "hello")
}

@Test func aChildKilledBySignalIsNotATimeout() async throws {
    let result = try await ProcessRunner().run("/bin/sh", ["-c", "echo oops >&2; kill -SEGV $$"], timeout: 30)
    #expect(!result.succeeded, "the crash is reported as it is, with its own status")
    #expect(result.stderr.contains("oops"))
}

@Test func aSlowChildTimesOut() async {
    let started = Date()
    await #expect(throws: CommandTimedOut.self) { try await ProcessRunner().run("/bin/sleep", ["5"], timeout: 0.5) }
    #expect(Date().timeIntervalSince(started) < 4)
}

@Test func aChildThatTrapsTermAndExitsIsStillATimeout() async {
    // The trap runs once the foreground sleep ends, so keep that sleep short; its output goes nowhere so the pipes close.
    let script = "trap 'exit 3' TERM; while true; do sleep 0.1 >/dev/null 2>&1; done"
    await #expect(throws: CommandTimedOut.self) { try await ProcessRunner().run("/bin/sh", ["-c", script], timeout: 0.5) }
}

@Test func writingStdinToAChildThatNeverReadsItDoesNotKillTheRunner() async throws {
    let big = String(repeating: "x", count: 1_000_000)
    let result = try await ProcessRunner().run("/usr/bin/true", [], stdin: big, timeout: 30)
    #expect(result.succeeded)
}
