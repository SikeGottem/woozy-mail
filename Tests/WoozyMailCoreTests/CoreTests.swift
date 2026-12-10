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

@Test func runnerHandlesLargeOutputAndRespectsByteCap() async throws {
    let result = try await ProcessRunner().run("/bin/sh", ["-c", "head -c 262144 /dev/zero | tr '\\0' 'a'"], timeout: 30)
    #expect(result.succeeded)
    #expect(result.stdout.utf8.count == 262_144)

    let capped = try await ProcessRunner(maxOutputBytes: 1024).run("/bin/sh", ["-c", "head -c 8192 /dev/zero | tr '\\0' 'b'"], timeout: 30)
    #expect(capped.succeeded)
    #expect(capped.stdout.utf8.count == 1024)
}

@Test func runnerRoundTripsLargeStdin() async throws {
    let payload = String(repeating: "hello-world-", count: 20_000)
    let result = try await ProcessRunner().run("/bin/cat", [], stdin: payload, timeout: 30)
    #expect(result.succeeded)
    #expect(result.stdout == payload)
}

@Test func runnerSigkillsChildThatIgnoresSigterm() async {
    let started = Date()
    let runner = ProcessRunner(killGrace: 0.2, drainGrace: 0.3)
    await #expect(throws: CommandTimedOut.self) {
        try await runner.run("/bin/sh", ["-c", "trap '' TERM; sleep 10"], timeout: 0.2)
    }
    #expect(Date().timeIntervalSince(started) < 4)
}

@Test func runnerDoesNotHangWhenGrandchildHoldsPipeOpen() async throws {
    let started = Date()
    let runner = ProcessRunner(killGrace: 0.3, drainGrace: 0.3)
    let result = try await runner.run("/bin/sh", ["-c", "echo done; (sleep 5) &"], timeout: 10)
    #expect(Date().timeIntervalSince(started) < 3)
    #expect(result.succeeded)
    #expect(result.stdout == "done\n")
}

@Test func runnerLaunchFailureThrowsMailError() async {
    await #expect(throws: MailError.self) {
        try await ProcessRunner().run("/nonexistent/woozy-mail-missing-binary", [], timeout: 5)
    }
}

@Test func localTimeCachesCalendarAndUpdatesOnPinAndFollowMac() {
    let sydney = LocalTime.sampleZone
    let melbourne = TimeZone(identifier: "Australia/Melbourne")!
    let newYork = TimeZone(identifier: "America/New_York")!
    let london = TimeZone(identifier: "Europe/London")!

    // Exercise state transitions & cache invalidation in isolation without polluting parallel tests.
    var state = LocalTime.State()
    let first = state.calendar(envZone: nil, systemZone: newYork)
    #expect(first.timeZone.identifier == sydney.identifier)
    #expect(state.cachedIdentifier == sydney.identifier)
    let second = state.calendar(envZone: nil, systemZone: newYork)
    #expect(first == second)

    // followMac switches to the system zone and tracks system zone changes.
    state.followsMac = true
    let nyCal = state.calendar(envZone: nil, systemZone: newYork)
    #expect(nyCal.timeZone.identifier == newYork.identifier)
    #expect(state.cachedIdentifier == newYork.identifier)
    let londonCal = state.calendar(envZone: nil, systemZone: london)
    #expect(londonCal.timeZone.identifier == london.identifier)

    // WOOZY_MAIL_TZ overrides followMac when unpinned.
    let envCal = state.calendar(envZone: melbourne, systemZone: london)
    #expect(envCal.timeZone.identifier == melbourne.identifier)

    // pinned overrides both WOOZY_MAIL_TZ and followMac.
    state.pinned = newYork
    let pinnedCal = state.calendar(envZone: melbourne, systemZone: london)
    #expect(pinnedCal.timeZone.identifier == newYork.identifier)
    state.pinned = nil
    #expect(state.calendar(envZone: nil, systemZone: london).timeZone.identifier == london.identifier)

    // Also verify the live LocalTime.calendar cache updates on pin/unpin (using Melbourne, same offset as Sydney).
    let liveBefore = LocalTime.calendar
    #expect(liveBefore == LocalTime.calendar)
    LocalTime.pinned = melbourne
    defer { LocalTime.pinned = nil }
    #expect(LocalTime.calendar.timeZone.identifier == melbourne.identifier)
    LocalTime.pinned = nil
    #expect(LocalTime.calendar.timeZone.identifier == sydney.identifier)
}
