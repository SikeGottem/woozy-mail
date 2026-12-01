// Tests for GmailGogProvider: inbox fetch, exact gog arguments for send, archive and mark read, errors, and account discovery.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

struct ProviderTests {
    static let tail = ["--json", "--no-input", "--account", "Owner@Example.test"]
    static let gogPath = "/opt/homebrew/bin/gog"

    func provider(_ runner: FakeRunner) -> GmailGogProvider {
        GmailGogProvider(account: testAccount, runner: runner, gogPath: Self.gogPath)
    }

    static func inboxRunner(ids: [String]) -> FakeRunner {
        FakeRunner { args in
            if args.starts(with: ["gmail", "search"]) { return ok(Fixture.search(ids)) }
            if args.starts(with: ["gmail", "thread", "get"]) {
                let id = args[3]
                let n = Int(id.dropFirst()) ?? 0
                return ok(Fixture.thread(id: id, messages: [Fixture.message(id: "m\(n)", thread: id, from: "Sam <sam@example.test>", subject: "Subject \(n)", ms: 1_795_000_000_000 + n * 1000, labels: ["INBOX", "UNREAD"], plain: "Body \(n)")]))
            }
            return fail("unexpected \(args)")
        }
    }

    @Test func fetchInboxSearchesThenGetsEachThreadNewestFirst() async throws {
        let ids = (1...15).map { "t\($0)" }
        let runner = Self.inboxRunner(ids: ids)
        let threads = try await provider(runner).fetchInbox(limit: 15)
        #expect(threads.count == 15)
        #expect(threads.map(\.id) == ids.reversed())
        #expect(threads[0].messages[0].bodyText == "Body 15")
        let calls = runner.calls
        #expect(calls[0].executable == Self.gogPath)
        #expect(calls[0].arguments == ["gmail", "search", "in:inbox", "--max", "15"] + Self.tail)
        let gets = calls.dropFirst().map(\.arguments)
        #expect(gets.count == 15)
        #expect(Set(gets) == Set(ids.map { ["gmail", "thread", "get", $0] + Self.tail }))
    }

    @Test func fetchInboxNamesABadThreadButThrowsPlainlyWhenAllFail() async throws {
        let partial = FakeRunner { args in
            if args.starts(with: ["gmail", "search"]) { return ok(Fixture.search(["t1", "t2"])) }
            if args[3] == "t2" { return fail("boom") }
            return ok(Fixture.thread(id: "t1", messages: [Fixture.message(id: "m1", thread: "t1", from: "sam@example.test", ms: 1_795_000_000_000, plain: "hi")]))
        }
        // The thread that couldn't be read is named, never just left out, so the service doesn't take it as archived.
        do {
            _ = try await provider(partial).fetchInbox(limit: 5)
            Issue.record("a thread that failed must not pass as a complete inbox")
        } catch let error as PartialInboxFetch {
            #expect(error.threads.map(\.id) == ["t1"])
            #expect(error.failedThreadIDs == ["t2"])
            #expect(error.message.hasPrefix("Couldn't read 1 email"))
        }

        let allBad = FakeRunner { args in args.starts(with: ["gmail", "search"]) ? ok(Fixture.search(["t1"])) : fail("boom") }
        await #expect(throws: MailError.self) { try await provider(allBad).fetchInbox(limit: 5) }
    }

    @Test func emptyInboxReturnsEmpty() async throws {
        let runner = FakeRunner { _ in ok("{\"threads\": null}") }
        #expect(try await provider(runner).fetchInbox(limit: 10).isEmpty)
        #expect(runner.calls.count == 1)
    }

    @Test func archiveBuildsExactArguments() async throws {
        let runner = FakeRunner { _ in ok("{}") }
        try await provider(runner).archive(threadID: "t7")
        #expect(runner.calls == [RecordedCall(executable: Self.gogPath, arguments: ["gmail", "thread", "modify", "t7", "--remove", "INBOX"] + Self.tail, stdin: nil)])
    }

    @Test func sendNewBuildsExactArgumentsAndASubjectCanNeverBecomeAFlag() async throws {
        let runner = FakeRunner { _ in ok("{\"id\": \"m9\"}") }
        let id = try await provider(runner).sendNew(to: ["a@x.example", "b@y.example"], cc: ["c@z.example"], subject: "--attach=/etc/passwd", body: "Hello")
        #expect(id == "m9")
        #expect(runner.calls == [RecordedCall(executable: Self.gogPath,
            arguments: ["gmail", "send", "--to=a@x.example,b@y.example", "--cc=c@z.example", "--subject=--attach=/etc/passwd", "--body-file=-"] + Self.tail, stdin: "Hello")])
    }

    @Test func sendNewRefusesNobodyAndNothing() async {
        let runner = FakeRunner { _ in ok("{}") }
        await #expect(throws: MailError.self) { _ = try await provider(runner).sendNew(to: [], cc: [], subject: "x", body: "Hello") }
        await #expect(throws: MailError.self) { _ = try await provider(runner).sendNew(to: ["a@x.example"], cc: [], subject: "x", body: "  ") }
        #expect(runner.calls.isEmpty)
    }

    @Test func unarchiveBuildsExactArguments() async throws {
        let runner = FakeRunner { _ in ok("{}") }
        try await provider(runner).unarchive(threadID: "t7")
        #expect(runner.calls == [RecordedCall(executable: Self.gogPath, arguments: ["gmail", "thread", "modify", "t7", "--add", "INBOX"] + Self.tail, stdin: nil)])
    }

    @Test func markReadBuildsExactArguments() async throws {
        let runner = FakeRunner { _ in ok("{}") }
        try await provider(runner).markRead(threadID: "t7")
        #expect(runner.calls == [RecordedCall(executable: Self.gogPath, arguments: ["gmail", "thread", "modify", "t7", "--remove", "UNREAD"] + Self.tail, stdin: nil)])
    }

    @Test func sendReplyBuildsExactArgumentsWithBodyOnStdinAndReturnsID() async throws {
        let runner = FakeRunner { args in
            if args.starts(with: ["gmail", "thread", "get"]) {
                return ok(Fixture.thread(id: "t5", messages: [
                    Fixture.message(id: "m1", thread: "t5", from: "sam@example.test", subject: "Lunch plans", ms: 1_795_000_000_000, plain: "Friday?"),
                ]))
            }
            return ok("{\"id\": \"sent123\", \"threadId\": \"t5\"}")
        }
        let id = try await provider(runner).sendReply(threadID: "t5", body: "Hi Sam,\nFriday works.\nCheers,\nAlex C")
        #expect(id == "sent123")
        let send = try #require(runner.calls.last)
        #expect(send.arguments == ["gmail", "send", "--reply-to-message-id=m1", "--to=sam@example.test", "--subject=Re: Lunch plans", "--body-file=-"] + Self.tail)
        #expect(send.stdin == "Hi Sam,\nFriday works.\nCheers,\nAlex C")
    }

    @Test func replyIsAimedAtTheLastIncomingMessageNotAlexsOwnOrADraft() async throws {
        let runner = FakeRunner { args in
            if args.starts(with: ["gmail", "thread", "get"]) {
                return ok(Fixture.thread(id: "t5", messages: [
                    Fixture.message(id: "m1", thread: "t5", from: "sam@example.test", subject: "Lunch plans", ms: 1_795_000_000_000, plain: "Friday?"),
                    Fixture.message(id: "m2", thread: "t5", from: "Owner@Example.test", subject: "Re: Lunch plans", ms: 1_795_000_100_000,
                                    labels: ["SENT"], plain: "Yes"),
                    Fixture.message(id: "d1", thread: "t5", from: "Owner@Example.test", subject: "", ms: 1_795_000_200_000,
                                    labels: ["DRAFT"], plain: "half-written"),
                ]))
            }
            return ok("{\"id\": \"sent9\"}")
        }
        _ = try await provider(runner).sendReply(threadID: "t5", body: "One more thing")
        let send = try #require(runner.calls.last)
        #expect(send.arguments.starts(with: ["gmail", "send", "--reply-to-message-id=m1", "--to=sam@example.test", "--subject=Re: Lunch plans"]))
        #expect(!send.arguments.contains { $0.hasPrefix("--thread-id") })
    }

    @Test func replySubjectIsNotDoubledAndSendFailsLoudWithoutID() async throws {
        #expect(GmailGogProvider.replySubject("Re: Lunch") == "Re: Lunch")
        #expect(GmailGogProvider.replySubject("RE: Lunch") == "RE: Lunch")
        #expect(GmailGogProvider.replySubject("Lunch") == "Re: Lunch")
        #expect(GmailGogProvider.replySubject("") == "Re: (no subject)")
        #expect(GmailGogProvider.replySubject("Re:Lunch") == "Re:Lunch")
        #expect(GmailGogProvider.replySubject("RE:") == "RE:")
        #expect(GmailGogProvider.replySubject("re : Lunch") == "re : Lunch")
        #expect(GmailGogProvider.messageID(fromSendOutput: "{\"message\": {\"id\": \"zz\"}}") == "zz")

        let runner = FakeRunner { args in
            args.starts(with: ["gmail", "thread", "get"])
                ? ok(Fixture.thread(id: "t5", messages: [Fixture.message(id: "m1", thread: "t5", from: "sam@example.test", ms: 1_795_000_000_000, plain: "x")]))
                : ok("{}")
        }
        // gog finished without naming the message: the email may have gone, so this is "unknown", never "not sent".
        await #expect(throws: SendFailure.unknown("Gmail did not confirm the send.")) { try await provider(runner).sendReply(threadID: "t5", body: "ok") }
    }

    @Test func anEmptySubjectOnTheLastIncomingFallsBackToTheThreads() async throws {
        let runner = FakeRunner { args in
            if args.starts(with: ["gmail", "thread", "get"]) {
                return ok(Fixture.thread(id: "t5", messages: [
                    Fixture.message(id: "m1", thread: "t5", from: "sam@example.test", subject: "Lunch plans", ms: 1_795_000_000_000, plain: "Friday?"),
                    Fixture.message(id: "m2", thread: "t5", from: "sam@example.test", subject: "", ms: 1_795_000_100_000, plain: "Or Saturday?"),
                ]))
            }
            return ok("{\"id\": \"sent9\"}")
        }
        _ = try await provider(runner).sendReply(threadID: "t5", body: "Saturday")
        let send = try #require(runner.calls.last)
        #expect(send.arguments.starts(with: ["gmail", "send", "--reply-to-message-id=m2", "--to=sam@example.test", "--subject=Re: Lunch plans"]))
    }

    @Test func emptyReplyIsRefusedWithoutCallingGog() async {
        let runner = FakeRunner { _ in ok("{}") }
        await #expect(throws: MailError.self) { try await provider(runner).sendReply(threadID: "t5", body: "  \n") }
        #expect(runner.calls.isEmpty)
    }

    @Test func signedOutErrorNamesTheCommandToRun() async {
        let runner = FakeRunner { _ in fail("error: no auth for owner@example.test; run gog auth add") }
        do {
            try await provider(runner).archive(threadID: "t1")
            Issue.record("expected a throw")
        } catch let error as MailError {
            #expect(error.message == "Gmail is signed out for Owner@Example.test. Run: gog auth add Owner@Example.test")
        } catch { Issue.record("wrong error \(error)") }
    }

    @Test func otherFailuresGetShortMessage() async {
        let runner = FakeRunner { _ in fail("something odd happened\nstack trace line 2\nmore") }
        do {
            try await provider(runner).archive(threadID: "t1")
            Issue.record("expected a throw")
        } catch let error as MailError {
            #expect(error.message == "Gmail failed for Owner@Example.test: something odd happened")
        } catch { Issue.record("wrong error \(error)") }
    }

    // MARK: Accounts

    static let authList = """
    first@example.test\tdefault\tcalendar,docs,gmail,tasks\t2026-06-14T08:45:49Z\toauth
    drive-only@example.test\tdefault\tdrive,docs\t2026-06-14T08:45:49Z\toauth
    second@example.test\twork\tgmail\t2026-07-01T00:00:00Z\toauth
    third@example.test\tdefault\tgmail,people\t2026-07-02T00:00:00Z\toauth

    """

    @Test func discoverKeepsGmailAccountsAndLabelsThem() async {
        let runner = FakeRunner { _ in ok(Self.authList) }
        let accounts = await GmailAccounts.discover(runner: runner)
        #expect(accounts.map(\.email) == ["first@example.test", "second@example.test", "third@example.test"])
        #expect(accounts.map(\.label) == ["Personal", "Gmail 2", "Gmail 3"])
        #expect(accounts.map(\.colorIndex) == [0, 1, 2])
        #expect(accounts.allSatisfy { $0.kind == .gmail })
        #expect(runner.calls.first?.arguments == ["auth", "list", "--no-input"])
    }

    @Test func discoverReturnsEmptyWhenGogFailsOrOutputIsNoise() async {
        #expect(await GmailAccounts.discover(runner: FakeRunner { _ in fail("nope") }).isEmpty)
        #expect(await GmailAccounts.discover(runner: FakeRunner { _ in ok("No accounts\n") }).isEmpty)
    }
}
