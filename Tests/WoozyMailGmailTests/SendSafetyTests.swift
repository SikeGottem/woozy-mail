// Tests what a Gmail reply hands to gog: named people, the message it answers, a clean subject, and nothing sent when someone has written since.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

@Suite struct GmailSendSafety {
    func provider(_ runner: CommandRunning) -> GmailGogProvider {
        GmailGogProvider(account: testAccount, runner: runner, gogPath: ProviderTests.gogPath, files: GmailGogProvider.launchFiles)
    }

    /// One thread, then gog's answer to the send.
    private func runner(_ messages: [[String: Any]], sent: String = "{\"id\": \"sent1\"}") -> FakeRunner {
        let thread = Fixture.thread(id: "t5", messages: messages)
        return FakeRunner { args in args.starts(with: ["gmail", "thread", "get"]) ? ok(thread) : ok(sent) }
    }

    @Test func replyAllNamesToAndCcItselfAndNeverUsesGogsOwnReplyAll() async throws {
        let fake = runner([Fixture.message(id: "m1", thread: "t5", from: "Sam <sam@example.test>", to: "owner@example.test, kim@example.test",
                                           ms: 1_795_000_000_000, plain: "Friday?", extraHeaders: [Fixture.header("Cc", "lee@example.test")])])
        _ = try await provider(fake).sendReply(threadID: "t5", body: "Hi", replyAll: true, attachments: [])
        let sent = try #require(fake.calls.last?.arguments)
        #expect(sent.contains("--to=sam@example.test,kim@example.test"))
        #expect(sent.contains("--cc=lee@example.test"))
        #expect(!sent.contains("--reply-all"))
    }

    @Test func aReplyGoesToReplyToNotToTheNoReplySender() async throws {
        let fake = runner([Fixture.message(id: "m1", thread: "t5", from: "Forms <no-reply@forms.example>", ms: 1_795_000_000_000, plain: "Enquiry",
                                           extraHeaders: [Fixture.header("Reply-To", "Priya <priya@client.example>")])])
        _ = try await provider(fake).sendReply(threadID: "t5", body: "Hi Priya", replyAll: false, attachments: [])
        #expect(fake.calls.last?.arguments.contains("--to=priya@client.example") == true)
    }

    @Test func aLineBreakHiddenInASubjectNeverReachesGog() async throws {
        // "Hi\r\nBcc: eve@x.example" as an encoded word.
        let fake = runner([Fixture.message(id: "m1", thread: "t5", from: "sam@example.test", subject: "=?UTF-8?Q?Hi=0D=0ABcc:_eve@x.example?=",
                                           ms: 1_795_000_000_000, plain: "x")])
        _ = try await provider(fake).sendReply(threadID: "t5", body: "Hi", replyAll: false, attachments: [])
        let subject = try #require(fake.calls.last?.arguments.first { $0.hasPrefix("--subject=") })
        #expect(subject == "--subject=Re: Hi Bcc: eve@x.example")
        #expect(subject.unicodeScalars.allSatisfy { !CharacterSet.newlines.contains($0) })
    }

    @Test func nothingIsSentWhenSomeoneWroteAfterTheReplyWasWritten() async {
        let fake = runner([
            Fixture.message(id: "m1", thread: "t5", from: "Alice <alice@example.test>", ms: 1_795_000_000_000, plain: "Friday?"),
            Fixture.message(id: "m2", thread: "t5", from: "Bob <bob@example.test>", ms: 1_795_000_100_000, plain: "Actually Friday is off"),
        ])
        await #expect(throws: SendFailure.newerMessage(id: "m2", from: "Bob")) {
            try await provider(fake).sendReply(threadID: "t5", body: "Friday works", replyAll: false, attachments: [], answering: "m1")
        }
        #expect(!fake.calls.contains { $0.arguments.starts(with: ["gmail", "send"]) }, "gog send was never run")
    }

    @Test func aReplyToTheNewestMessageGoes() async throws {
        let fake = runner([Fixture.message(id: "m1", thread: "t5", from: "alice@example.test", ms: 1_795_000_000_000, plain: "Friday?")])
        let id = try await provider(fake).sendReply(threadID: "t5", body: "Yes", replyAll: false, attachments: [], answering: "m1")
        #expect(id == "sent1")
    }

    @Test func aSendThatTimesOutIsUnknownNotRefused() async {
        struct Slow: CommandRunning {
            let thread: String
            func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
                if arguments.starts(with: ["gmail", "thread", "get"]) { return ok(thread) }
                throw CommandTimedOut(tool: "gog", seconds: 90)
            }
        }
        let slow = Slow(thread: Fixture.thread(id: "t5", messages: [Fixture.message(id: "m1", thread: "t5", from: "sam@example.test", ms: 1_795_000_000_000, plain: "x")]))
        do {
            _ = try await provider(slow).sendReply(threadID: "t5", body: "Hi")
            Issue.record("a timeout is not a send that worked")
        } catch {
            #expect(SendFailure.from(error) == .unknown("gog took longer than 90 seconds."))
        }
    }

    @Test func anInboxAnswerWithNoListIsNotAnEmptyInbox() throws {
        #expect(throws: MailError.self) { try GmailParsing.decodeSearch("{}") }
        #expect(throws: MailError.self) { try GmailParsing.decodeSearch(#"{"result":{"threads":[{"id":"t1"}]}}"#) }
        #expect(try GmailParsing.decodeSearch(#"{"threads":[]}"#).isEmpty)
        #expect(try GmailParsing.decodeSearch(#"{"threads":null,"nextPageToken":""}"#).isEmpty, "gog names the list even when it is empty")
        #expect(try GmailParsing.decodeSearch(#"{"threads":[{"id":"t1"}]}"#).map(\.id) == ["t1"])
    }
}

/// Lines the log was given for one area.
private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String] = []
    func add(_ line: String) { lock.withLock { all.append(line) } }
    func about(_ area: String) -> [String] { lock.withLock { all.filter { $0.contains("[\(area)]") } } }
}

@Suite(.serialized) struct GmailFailureLog {
    /// The log is one shared thing, so this account's label is one no other test uses, and only its lines are looked at.
    private let probe = MailAccount(email: "probe.owner@example.test", kind: .gmail, label: "LogProbe", colorIndex: 0)

    @Test func aFailedCommandIsLoggedWithoutItsIdOrAnyAddress() async {
        let seen = Seen()
        Log.use { seen.add($0) }
        defer { Log.use(nil) }
        let runner = FakeRunner { _ in fail("Error 404: thread 18c2f0a9b1 not found for probe.owner@example.test") }
        let gmail = GmailGogProvider(account: probe, runner: runner, gogPath: ProviderTests.gogPath, files: GmailGogProvider.launchFiles)
        _ = try? await gmail.fetchThread(id: "18c2f0a9b1")
        let lines = seen.about("gmail LogProbe")
        #expect(lines.count == 1)
        #expect(lines.first?.contains("gmail thread get exited 1") == true)
        #expect(lines.first?.contains("probe.owner@example.test") == false, "no address")
        #expect(lines.first?.contains("<address>") == true)
    }

    @Test func aTimeoutIsLogged() async {
        struct Slow: CommandRunning {
            func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
                throw CommandTimedOut(tool: "gog", seconds: 90)
            }
        }
        let seen = Seen()
        Log.use { seen.add($0) }
        defer { Log.use(nil) }
        let gmail = GmailGogProvider(account: probe, runner: Slow(), gogPath: ProviderTests.gogPath, files: GmailGogProvider.launchFiles)
        _ = try? await gmail.fetchThread(id: "t1")
        #expect(seen.about("gmail LogProbe").first?.hasSuffix("gmail thread get timed out: gog took longer than 90 seconds.") == true)
    }
}
