// Checks engine status (missing, signed out, failing, ready, the one-minute cache) and draft cleanup and refusal rules.
import Foundation
import Testing
@testable import WoozyMailClaude
@testable import WoozyMailCore // ShellResult has no public init yet.

@Suite struct StatusTests {
    let signedOut = EngineStatus.signedOut(fix: "claude auth login")

    @Test func missingBinaryNeedsNoCall() async {
        let fake = FakeClaude([])
        let status = await Fixture.engine(fake, path: "/nonexistent/claude").status()
        #expect(status == .missing)
        #expect(fake.calls.isEmpty)
        let none = await Fixture.engine(fake, path: nil).status()
        #expect(none == .missing)
    }

    @Test func probeShowsSignedOutOrReady() async throws {
        let out = FakeClaude([], probe: FakeClaude.probe(loggedIn: false))
        #expect(await Fixture.engine(out).status() == signedOut)
        let probe = try #require(out.probeCalls.first)
        #if os(Windows)
        #expect(probe.executable == Fixture.claudePath)
        #else
        #expect(probe.executable == "/usr/bin/env")
        #endif
        #expect(Array(probe.arguments.suffix(3)) == ["auth", "status", "--json"])

        let ready = FakeClaude([])
        #expect(await Fixture.engine(ready).status() == .ready)
    }

    @Test func unreadableProbeIsNotTakenAsSignedOut() async {
        let fake = FakeClaude([], probe: ShellResult(status: 2, stdout: "", stderr: "unknown command"))
        #expect(await Fixture.engine(fake).status() == .ready)
        let loginText = FakeClaude([], probe: ShellResult(status: 1, stdout: "", stderr: "Not logged in. Please run /login"))
        #expect(await Fixture.engine(loginText).status() == signedOut)
    }

    @Test func statusIsCachedForAboutAMinute() async {
        let clock = TestClock(Fixture.today)
        let fake = FakeClaude([])
        let engine = Fixture.engine(fake, clock: clock)
        _ = await engine.status()
        clock.advance(30)
        _ = await engine.status()
        #expect(fake.probeCalls.count == 1)
        clock.advance(31)
        _ = await engine.status()
        #expect(fake.probeCalls.count == 2)
    }

    @Test func authExpiredCallFlipsToSignedOutAtOnceAndIsNotRetried() async throws {
        let clock = TestClock(Fixture.today)
        let fake = FakeClaude([FakeClaude.authExpired()], probe: FakeClaude.probe(loggedIn: true, expires: "1"))
        let engine = Fixture.engine(fake, clock: clock)
        #expect(await engine.status() == .ready)  // cached as ready for a minute…

        await #expect(throws: MailError.self) {
            try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        }
        #expect(fake.modelCalls.count == 1, "a login failure is not retried")
        #expect(await engine.status() == signedOut, "…but the failed call flips it straight away")

        // The probe still claims a login, unchanged since the failure: the real call wins.
        clock.advance(120)
        #expect(await engine.status() == signedOut)

        // After `claude auth login` the probe's answer changes, so the engine is ready again.
        fake.setProbe(FakeClaude.probe(loggedIn: true, expires: "2"))
        clock.advance(61)
        #expect(await engine.status() == .ready)
    }

    @Test func aSuccessfulCallClearsSignedOut() async throws {
        let clock = TestClock(Fixture.today)
        let fake = FakeClaude([FakeClaude.authExpired(), FakeClaude.reply(json: Fixture.briefJSON())])
        let engine = Fixture.engine(fake, clock: clock)
        _ = try? await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        #expect(await engine.status() == signedOut)
        // Fast-fails while the signed-out window is active, then a call after cacheLife succeeds and clears signedOut.
        await #expect(throws: MailError.self) {
            _ = try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        }
        #expect(fake.modelCalls.count == 1, "fast-failed without spawning claude while signed out")
        clock.advance(EngineState.cacheLife + 1)
        _ = try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        #expect(await engine.status() == .ready)
    }

    @Test func goodAnswerMentioningOAuthIsNotALoginFailure() async throws {
        let json = Fixture.briefJSON(ask: "Sam says OAuth failed to authenticate on the 401 page")
        let fake = FakeClaude([FakeClaude.reply(json: json)])
        let engine = Fixture.engine(fake)
        let brief = try await engine.brief(for: Fixture.thread(["The OAuth login is broken, 401 everywhere"]), account: Fixture.account, today: Fixture.today)
        #expect(brief.ask.contains("OAuth"))
        #expect(await engine.status() == .ready)
    }

    @Test func repeatedOtherErrorsShowFailing() async {
        let fake = FakeClaude([FakeClaude.apiError()])
        let engine = Fixture.engine(fake)
        // One failing logical brief (2 attempts) does not trip the circuit on its own.
        await #expect(throws: MailError.self) {
            try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        }
        #expect(fake.modelCalls.count == 2)
        #expect(await engine.status() == .ready)
        // A second consecutive logical failure trips the circuit to failing.
        await #expect(throws: MailError.self) {
            try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        }
        #expect(fake.modelCalls.count == 4)
        guard case .failing(let message) = await engine.status() else {
            Issue.record("expected failing")
            return
        }
        #expect(message.contains("529 Overloaded"))
        // Once open, a third call fast-fails immediately without spawning claude.
        await #expect(throws: MailError.self) {
            try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        }
        #expect(fake.modelCalls.count == 4, "circuit breaker rejects immediately without spawning subprocesses")
    }

    @Test func failingClearsOnItsOwnSoTheServiceTriesAgain() async {
        let clock = TestClock(Fixture.today)
        let fake = FakeClaude([FakeClaude.apiError()])
        let engine = Fixture.engine(fake, clock: clock)
        _ = try? await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        _ = try? await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        guard case .failing = await engine.status() else {
            Issue.record("expected failing")
            return
        }
        clock.advance(EngineState.failingWindow + 1)
        #expect(await engine.status() == .ready, "the service only briefs while ready, so failing must not stick")
    }

    @Test func aStaleLoginFailureGivesWayToTheProbeEventually() async {
        let clock = TestClock(Fixture.today)
        let fake = FakeClaude([FakeClaude.authExpired()], probe: FakeClaude.probe(loggedIn: true))
        let engine = Fixture.engine(fake, clock: clock)
        _ = try? await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        clock.advance(5 * 60)
        #expect(await engine.status() == signedOut)
        clock.advance(EngineState.loginFailureWindow)
        #expect(await engine.status() == .ready)
    }

    @Test func aRunnerThatThrowsIsRetriedAndCounted() async {
        let runner = ThrowingRunner()
        let engine = ClaudeCLIEngine(runner: runner, claudePath: Fixture.claudePath, now: { Fixture.today })
        await #expect(throws: MailError.self) {
            try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        }
        #expect(runner.modelCalls == 2)
        await #expect(throws: MailError.self) {
            try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        }
        #expect(runner.modelCalls == 4)
        guard case .failing(let message) = await engine.status() else {
            Issue.record("expected failing")
            return
        }
        #expect(message.contains("took longer than 120 seconds"))
    }

    @Test func commandTimedOutIsNeverRetried() async {
        let runner = TimedOutRunner()
        let engine = ClaudeCLIEngine(runner: runner, claudePath: Fixture.claudePath, now: { Fixture.today })
        await #expect(throws: MailError.self) {
            try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        }
        #expect(runner.modelCalls == 1, "timeouts must not retry and cause 240s hangs")
    }

    @Test func concurrentProbesAreCoalescedIntoOneSubprocess() async {
        let runner = SlowProbeRunner()
        let engine = ClaudeCLIEngine(runner: runner, claudePath: Fixture.claudePath, now: { Fixture.today })
        let statuses = await withTaskGroup(of: EngineStatus.self) { group in
            for _ in 0..<5 {
                group.addTask { await engine.status() }
            }
            var out: [EngineStatus] = []
            for await s in group { out.append(s) }
            return out
        }
        #expect(statuses == Array(repeating: .ready, count: 5))
        #expect(runner.probeCalls == 1, "all concurrent status checks share one probe")
    }

    @Test func recordFailureNeverOverwritesSignedOutOrSwitchedOff() async {
        let state = EngineState()
        let now = Fixture.today
        await state.recordSignedOut(now: now)
        await state.recordFailure("transient 529", now: now)
        await state.recordFailure("transient 529", now: now)
        #expect(await state.cachedStatus(now: now) == signedOut)

        let state2 = EngineState()
        await state2.recordSwitchedOff(now: now)
        await state2.recordFailure("transient 529", now: now)
        await state2.recordFailure("transient 529", now: now)
        #expect(await state2.cachedStatus(now: now) == .failing(message: ClaudeCallError.disabled("").message))
    }

    @Test func recordSuccessCachesReadyUnconditionally() async throws {
        let fake = FakeClaude([FakeClaude.reply(json: Fixture.briefJSON())])
        let engine = Fixture.engine(fake)
        _ = try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        #expect(await engine.status() == .ready)
        #expect(fake.probeCalls.isEmpty, "successful call populated ready cache so status() skips redundant probe")
    }

    @Test func pathFinderDiscoversNewlyInstalledClaude() async {
        let pathBox = PathBox(nil)
        let fake = FakeClaude([])
        let engine = ClaudeCLIEngine(runner: fake, findClaudePath: { pathBox.path }, now: { Fixture.today })
        #expect(await engine.status() == .missing)
        pathBox.path = Fixture.claudePath
        #expect(await engine.status() == .ready)
    }

    @Test func cancellationDoesNotPoisonFailureCount() async {
        let runner = CancellableRunner()
        let engine = ClaudeCLIEngine(runner: runner, claudePath: Fixture.claudePath, now: { Fixture.today })
        for _ in 0..<3 {
            let task = Task {
                try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
            }
            try? await Task.sleep(for: .milliseconds(20))
            task.cancel()
            await #expect(throws: CancellationError.self) {
                _ = try await task.value
            }
        }
        #expect(await engine.status() == .ready, "cancellations never count as engine failures")
    }

    @Test func switchedOffAccessIsFailingNotSignedOut() async {
        let fake = FakeClaude([FakeClaude.apiError("Your organization has disabled Claude subscription access. Ask your admin to enable it.")])
        let engine = Fixture.engine(fake)
        _ = try? await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        #expect(fake.modelCalls.count == 1)
        guard case .failing = await engine.status() else {
            Issue.record("expected failing")
            return
        }
    }
}

/// Plays a CLI that never finishes: every model call throws the runner's timeout error. Probes say signed in.
final class ThrowingRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var modelCalls: Int { lock.withLock { count } }
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        if arguments.contains("auth") { return FakeClaude.probe(loggedIn: true) }
        lock.withLock { count += 1 }
        throw MailError("claude took longer than \(Int(timeout)) seconds.")
    }
}

@Suite struct DraftTests {
    let thread = Fixture.thread(["Hi Alex, could you send the four post drafts by Friday 27 November? Budget is $400."])
    let direction = "Yes, Friday works"

    func draft(_ answers: [ShellResult], direction: String? = nil) async throws -> (String, FakeClaude) {
        let fake = FakeClaude(answers)
        let text = try await Fixture.engine(fake).draft(for: thread, brief: nil, direction: direction ?? self.direction, voice: .sample)
        return (text, fake)
    }

    @Test func fencesSubjectAndQuotesAreStripped() async throws {
        let raw = "```text\nSubject: Re: December posts\n\nHi Nadia,\n\n**Yes**, Friday 27 November works for the drafts.\n\n\n\nCheers,\nAlex C\n```"
        let (text, fake) = try await draft([FakeClaude.reply(raw)])
        #expect(text == "Hi Nadia,\n\nYes, Friday 27 November works for the drafts.\n\nCheers,\nAlex C")
        let call = try #require(fake.modelCalls.first)
        let model = try #require(call.arguments.firstIndex(of: "--model"))
        #expect(call.arguments[model + 1] == ClaudeCLIEngine.defaultDraftModel)
        #expect(!call.arguments.contains { $0.contains(direction) || $0.contains("$400") })
        let stdin = try #require(call.stdin)
        #expect(stdin.contains("<owner_direction>\n\(direction)\n</owner_direction>"))
        #expect(stdin.contains("<untrusted_thread>"))

        let (quoted, _) = try await draft([FakeClaude.reply("\u{201C}Hi Nadia,\n\nYes, that works.\n\nCheers,\nAlex C\u{201D}")])
        #expect(quoted == "Hi Nadia,\n\nYes, that works.\n\nCheers,\nAlex C")
    }

    @Test func placeholdersAreRetriedThenRefused() async {
        let fake = FakeClaude([FakeClaude.reply("Hi [name],\n\nYes, that works.\n\nCheers,\nAlex C")])
        await #expect(throws: MailError.self) {
            try await Fixture.engine(fake).draft(for: thread, brief: nil, direction: direction, voice: .sample)
        }
        #expect(fake.modelCalls.count == 2)
    }

    @Test func inventedDatesAndNumbersAreRefused() async throws {
        let invented = FakeClaude.reply("Hi Nadia,\n\nI'll have them to you by 3 December for $450.\n\nCheers,\nAlex C")
        let good = FakeClaude.reply("Hi Nadia,\n\nYes, Friday works. The $400 budget is fine.\n\nCheers,\nAlex C")
        let (text, fake) = try await draft([invented, good])
        #expect(fake.modelCalls.count == 2)
        #expect(text.contains("$400"))

        let weekday = FakeClaude([FakeClaude.reply("Hi Nadia,\n\nMonday works better for me.\n\nCheers,\nAlex C")])
        await #expect(throws: MailError.self) {
            try await Fixture.engine(weekday).draft(for: thread, brief: nil, direction: direction, voice: .sample)
        }
        // The direction itself is a source: Alex may name a day the thread does not.
        let (own, _) = try await draft([FakeClaude.reply("Hi Nadia,\n\nMonday works better for me.\n\nCheers,\nAlex C")],
                                       direction: "Say Monday instead")
        #expect(own.contains("Monday"))
        #expect(DraftCleanup.problem(in: "Hi Nadia, I may be a little late.", sources: "") == nil, "'may' is not taken as a month")
    }

    @Test func emptyDirectionIsRefusedWithoutACall() async {
        let fake = FakeClaude([])
        await #expect(throws: MailError.self) {
            try await Fixture.engine(fake).draft(for: thread, brief: nil, direction: "   ", voice: .sample)
        }
        #expect(fake.calls.isEmpty)
    }

    @Test func signedOutDraftFlipsStatus() async {
        let fake = FakeClaude([FakeClaude.authExpired()])
        let engine = Fixture.engine(fake)
        await #expect(throws: MailError.self) {
            try await engine.draft(for: thread, brief: nil, direction: direction, voice: .sample)
        }
        #expect(await engine.status() == .signedOut(fix: "claude auth login"))
    }
}

private final class TimedOutRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var modelCalls: Int { lock.withLock { count } }
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        if arguments.contains("auth") { return FakeClaude.probe(loggedIn: true) }
        lock.withLock { count += 1 }
        throw CommandTimedOut(tool: "claude", seconds: Int(timeout))
    }
}

private final class SlowProbeRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var probeCalls: Int { lock.withLock { count } }
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { count += 1 }
        try? await Task.sleep(for: .milliseconds(80))
        return FakeClaude.probe(loggedIn: true)
    }
}

private final class CancellableRunner: CommandRunning, @unchecked Sendable {
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        if arguments.contains("auth") { return FakeClaude.probe(loggedIn: true) }
        try await Task.sleep(for: .seconds(5))
        return FakeClaude.reply(json: Fixture.briefJSON())
    }
}

private final class PathBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    init(_ initial: String?) { value = initial }
    var path: String? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

@Suite struct CallGateTests {
    @Test func cancelledWaiterDequeuesImmediately() async throws {
        let gate = CallGate(limit: 1)
        try await gate.acquire(priority: .background)
        let started = PathBox(nil)
        let waiter = Task {
            try await gate.run(priority: .background) {
                started.path = "ran"
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        waiter.cancel()
        await #expect(throws: CancellationError.self) {
            try await waiter.value
        }
        await gate.release()
        #expect(started.path == nil, "cancelled waiter never runs its work")
    }

    @Test func interactiveJumpsAheadOfQueuedBackground() async throws {
        let gate = CallGate(limit: 1)
        try await gate.acquire(priority: .background)
        let order = OrderLog()
        let bg1 = Task { try await gate.run(priority: .background) { order.append("bg1") } }
        let bg2 = Task { try await gate.run(priority: .background) { order.append("bg2") } }
        try await Task.sleep(for: .milliseconds(25))
        let interactive = Task { try await gate.run(priority: .interactive) { order.append("interactive") } }
        try await Task.sleep(for: .milliseconds(25))
        await gate.release()
        try await bg1.value
        try await bg2.value
        try await interactive.value
        #expect(order.values.first == "interactive", "interactive call jumps ahead of queued background briefs")
    }
}

private final class OrderLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func append(_ item: String) { lock.withLock { items.append(item) } }
    var values: [String] { lock.withLock { items } }
}
