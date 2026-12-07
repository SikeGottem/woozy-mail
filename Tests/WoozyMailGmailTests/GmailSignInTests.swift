// Tests adding a Gmail account through gog with a fake runner: the exact argument array, the sign-in link passed on, and every way it stops (cancelled, gog missing, no Google key, bad address, timeout, declined, gog's own failure).
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

/// Plays a gog that prints `pieces`, then ends with `status`; or waits until cancelled; or throws `error`. Records each call.
private final class FakeGog: CommandStreaming, @unchecked Sendable {
    enum Ending { case exit(Int32), waitForCancel, throwing(any Error) }
    private let lock = NSLock()
    private var log: [[String]] = []
    var pieces: [String] = []
    var stderr = ""
    var ending: Ending = .exit(0)
    var listOutput = ShellResult(status: 0, stdout: "default\tDesktop app\n", stderr: "")

    var calls: [[String]] { lock.withLock { log } }

    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { log.append(arguments) }
        return listOutput
    }

    func stream(_ executable: String, _ arguments: [String], timeout: TimeInterval, output: @escaping @Sendable (String) -> Void) async throws -> ShellResult {
        lock.withLock { log.append(arguments) }
        for piece in pieces { output(piece) }
        switch ending {
        case .exit(let status):
            return ShellResult(status: status, stdout: pieces.joined(), stderr: stderr)
        case .waitForCancel:
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            throw CancellationError()
        case .throwing(let error):
            throw error
        }
    }
}

private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [GmailAddProgress] = []
    func add(_ event: GmailAddProgress) { lock.withLock { list.append(event) } }
    var all: [GmailAddProgress] { lock.withLock { list } }
}

@Suite("Adding Gmail through gog")
struct GmailSignInTests {
    @Test func runsGogsOwnAddAsAnArgumentArrayAndPassesTheLinkOn() async throws {
        let gog = FakeGog()
        gog.pieces = ["Opening browser for authorization...\n", "If the browser doesn't open, visit this URL:\nhttps://accounts.google.com/o/oauth2/auth?client_id=x&state=y\n"]
        let events = Events()
        let added = try await GmailSignIn(runner: gog, gogPath: "/opt/homebrew/bin/gog").add("  sam@example.com ") { events.add($0) }
        #expect(added == "sam@example.com")
        #expect(gog.calls == [["auth", "add", "sam@example.com", "--services", "gmail,calendar"]])
        #expect(events.all == [.openingBrowser, .signInPage(URL(string: "https://accounts.google.com/o/oauth2/auth?client_id=x&state=y")!)])
    }

    @Test func aLinkSplitAcrossTwoReadsIsFoundOnceWhole() async throws {
        let gog = FakeGog()
        gog.pieces = ["visit this URL:\nhttps://accounts.google.com/o/oa", "uth2/auth?client_id=x\n"]
        let events = Events()
        _ = try await GmailSignIn(runner: gog, gogPath: "/gog").add("sam@example.com") { events.add($0) }
        #expect(events.all == [.signInPage(URL(string: "https://accounts.google.com/o/oauth2/auth?client_id=x")!)])
    }

    @Test func onlyAGoogleSignInPageIsEverOffered() {
        #expect(GmailSignIn.signInPage(in: "visit http://accounts.google.com/x\n") == nil)
        #expect(GmailSignIn.signInPage(in: "visit https://accounts.google.com.evil.example/x\n") == nil)
        #expect(GmailSignIn.signInPage(in: "visit https://example.com/?next=https://accounts.google.com/\n") == nil)
        #expect(GmailSignIn.signInPage(in: "visit https://accounts.google.com/o/oauth2/auth?a=b\n")?.host == "accounts.google.com")
    }

    @Test func cancellingStopsGogAndAddsNothing() async throws {
        let gog = FakeGog()
        gog.ending = .waitForCancel
        let task = Task { try await GmailSignIn(runner: gog, gogPath: "/gog").add("sam@example.com") { _ in } }
        try await Task.sleep(for: .milliseconds(30))
        task.cancel()
        await #expect(throws: GmailAddProblem.cancelled) { try await task.value }
    }

    @Test func gogMissingIsSaidBeforeAnythingRuns() async throws {
        let gog = FakeGog()
        let signIn = GmailSignIn(runner: gog, gogPath: nil)
        #expect(await signIn.readiness() == .gogMissing)
        await #expect(throws: GmailAddProblem.gogMissing) { try await signIn.add("sam@example.com") { _ in } }
        #expect(gog.calls.isEmpty)
    }

    @Test func noGoogleKeyIsFoundBeforeAndDuringTheAdd() async throws {
        let gog = FakeGog()
        gog.listOutput = ShellResult(status: 0, stdout: "", stderr: "No OAuth client credentials stored\n")
        let signIn = GmailSignIn(runner: gog, gogPath: "/gog")
        #expect(await signIn.readiness() == .noCredentials)
        #expect(gog.calls == [["auth", "credentials", "list", "--no-input"]])

        let adding = FakeGog()
        adding.stderr = "OAuth client credentials missing (OAuth client ID JSON).\nThen run: gog auth credentials <credentials.json> (expected at /x)\n"
        adding.ending = .exit(1)
        await #expect(throws: GmailAddProblem.noCredentials) { try await GmailSignIn(runner: adding, gogPath: "/gog").add("sam@example.com") { _ in } }
    }

    @Test func aReadinessAnswerThatCantBeReadCountsAsReady() async {
        let gog = FakeGog()
        gog.listOutput = ShellResult(status: 2, stdout: "", stderr: "unknown flag\n")
        #expect(await GmailSignIn(runner: gog, gogPath: "/gog").readiness() == nil)
    }

    @Test(arguments: ["", "sam", "sam@", "--services=all@example.com", "-x@example.com", "sam example@example.com", "a@b.c", "sam@example.com --force",
                      "sam@example.com\n--services", "a@b@example.com"])
    func aBadAddressNeverReachesGog(_ typed: String) async {
        let gog = FakeGog()
        await #expect(throws: GmailAddProblem.badAddress) { try await GmailSignIn(runner: gog, gogPath: "/gog").add(typed) { _ in } }
        #expect(gog.calls.isEmpty)
    }

    @Test func aTimeoutSaysHowLongItWaited() async {
        let gog = FakeGog()
        gog.ending = .throwing(CommandTimedOut(tool: "gog", seconds: 300))
        await #expect(throws: GmailAddProblem.timedOut(minutes: 5)) { try await GmailSignIn(runner: gog, gogPath: "/gog").add("sam@example.com") { _ in } }
        #expect(GmailSignIn.timeout >= 120)
    }

    @Test func aDeclinedSignInAndGogsOwnFailureAreSaidPlainly() async {
        let declined = FakeGog()
        declined.stderr = "authorization canceled: access_denied\n"
        declined.ending = .exit(1)
        await #expect(throws: GmailAddProblem.declined) { try await GmailSignIn(runner: declined, gogPath: "/gog").add("sam@example.com") { _ in } }

        let other = FakeGog()
        other.stderr = "some noise\nFailed to exchange code for token: oauth2: server response at https://oauth2.googleapis.com/token?code=SECRET-CODE\n"
        other.ending = .exit(1)
        do {
            _ = try await GmailSignIn(runner: other, gogPath: "/gog").add("sam@example.com") { _ in }
            Issue.record("expected a failure")
        } catch let problem as GmailAddProblem {
            let words = problem.localizedDescription
            #expect(words.hasPrefix("gog couldn't add it: Failed to exchange code for token"))
            #expect(!words.contains("SECRET-CODE"))
        } catch {
            Issue.record("unexpected \(error)")
        }
    }
}
