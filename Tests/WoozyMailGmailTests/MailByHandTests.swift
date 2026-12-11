// Tests the exact gog arguments for star, mark unread, search, attachments, reply to the sender only, Bcc and files, and reading stars and attachments out of Gmail's JSON.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

struct MailByHandProviderTests {
    static let tail = ProviderTests.tail
    static let gogPath = ProviderTests.gogPath

    func provider(_ runner: FakeRunner, files: URL? = nil) -> GmailGogProvider {
        GmailGogProvider(account: testAccount, runner: runner, gogPath: Self.gogPath, files: files ?? GmailGogProvider.launchFiles)
    }

    @Test func starAndUnreadBuildExactArguments() async throws {
        let runner = FakeRunner { _ in ok("{}") }
        let gmail = provider(runner)
        try await gmail.markUnread(threadID: "t7")
        try await gmail.setStarred(threadID: "t7", true)
        try await gmail.setStarred(threadID: "t7", false)
        #expect(runner.calls.map(\.arguments) == [
            ["gmail", "thread", "modify", "t7", "--add", "UNREAD"] + Self.tail,
            ["gmail", "thread", "modify", "t7", "--add", "STARRED"] + Self.tail,
            ["gmail", "thread", "modify", "t7", "--remove", "STARRED"] + Self.tail,
        ])
    }

    @Test func searchPutsTheQueryLastAfterTwoDashesSoItCanNeverBeAFlag() async throws {
        let runner = FakeRunner { args in
            if args.starts(with: ["gmail", "search"]) { return ok(Fixture.search(["t1"])) }
            return ok(Fixture.thread(id: "t1", messages: [Fixture.message(id: "m1", thread: "t1", from: "sam@example.test", ms: 1_795_000_000_000, plain: "hi")]))
        }
        let found = try await provider(runner).search("-in:inbox --account=evil@x.example invoice", limit: 30)
        #expect(found.map(\.id) == ["t1"])
        #expect(runner.calls[0].arguments == ["gmail", "search", "--max=30"] + Self.tail + ["--", "-in:inbox --account=evil@x.example invoice"])
        #expect(runner.calls[1].arguments == ["gmail", "thread", "get", "t1"] + Self.tail)
    }

    @Test func emptySearchRunsNothing() async throws {
        let runner = FakeRunner { _ in ok("{}") }
        #expect(try await provider(runner).search("   ", limit: 30).isEmpty)
        #expect(runner.calls.isEmpty)
    }

    @Test func attachmentIsFetchedOnceIntoASafeFileName() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-gmail-tests-\(UUID().uuidString)", isDirectory: true)
        let runner = FakeRunner { args in
            // gog writes the file where --out says.
            if let out = args.first(where: { $0.hasPrefix("--out=") }) {
                FileManager.default.createFile(atPath: String(out.dropFirst("--out=".count)), contents: Data("pdf".utf8))
            }
            return ok("{}")
        }
        let gmail = provider(runner, files: folder)
        let url = try await gmail.attachment(messageID: "m1", attachmentID: "ANGjdJ8long", name: "../../proof v2.pdf")
        #expect(url.lastPathComponent == "proof v2.pdf")
        #expect(url.path.hasPrefix(folder.path))
        // Marked as downloaded, so Gatekeeper checks it before it opens.
        #expect(Quarantine.isMarked(url))
        #expect(runner.calls.count == 1)
        // The ids come last, after "--": an attachment id can start with a dash.
        // gog writes to a unique sibling .part temp file, which is quarantined before moving to `url`.
        let args = runner.calls[0].arguments
        #expect(args.starts(with: ["gmail", "attachment"]))
        let outFlag = try #require(args.first { $0.hasPrefix("--out=") })
        let outURL = URL(fileURLWithPath: String(outFlag.dropFirst("--out=".count)))
        #expect(outURL.deletingLastPathComponent().standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL)
        #expect(outURL.lastPathComponent.hasPrefix(".") && outURL.lastPathComponent.hasSuffix(".part"))
        #expect(Array(args.dropFirst(3)) == Self.tail + ["--", "m1", "ANGjdJ8long"])
        #expect(!FileManager.default.fileExists(atPath: outURL.nativeFilePath), "temp .part file is cleaned up")
        #expect(try Data(contentsOf: url) == Data("pdf".utf8))
        let again = try await gmail.attachment(messageID: "m1", attachmentID: "ANGjdJ8long", name: "../../proof v2.pdf")
        #expect(again == url)
        #expect(runner.calls.count == 1, "a file already fetched this launch is reused")
    }

    @Test func failedAttachmentDownloadCleansUpTempAndNeverPoisonsCache() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-gmail-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        final class FlakyAttachmentRunner: CommandRunning, @unchecked Sendable {
            private let lock = NSLock()
            private var attempt = 0
            func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
                let current = lock.withLock { attempt += 1; return attempt }
                if let out = arguments.first(where: { $0.hasPrefix("--out=") }) {
                    let path = String(out.dropFirst("--out=".count))
                    let outURL = URL(fileURLWithPath: path)
                    if current == 1 {
                        // Simulate gog writing truncated data before exiting non-zero.
                        try Data("partial".utf8).write(to: outURL)
                        return fail("connection reset")
                    }
                    if current == 2 {
                        // Simulate gog writing partial data before timing out.
                        try Data("half".utf8).write(to: outURL)
                        throw CommandTimedOut(tool: "gog", seconds: 90)
                    }
                    try Data("complete-pdf".utf8).write(to: outURL)
                }
                return ok("{}")
            }
        }

        let runner = FlakyAttachmentRunner()
        let gmail = GmailGogProvider(account: testAccount, runner: runner, gogPath: Self.gogPath, files: folder)
        let subfolder = folder.appendingPathComponent("m1-" + GmailGogProvider.shortHash("att-bad"), isDirectory: true)
        let target = subfolder.appendingPathComponent("report.pdf")

        // First attempt fails after partial write: neither cache target nor .part temp may remain.
        await #expect(throws: MailError.self) {
            _ = try await gmail.attachment(messageID: "m1", attachmentID: "att-bad", name: "report.pdf")
        }
        #expect(!FileManager.default.fileExists(atPath: target.nativeFilePath))
        let afterFirst = (try? FileManager.default.contentsOfDirectory(atPath: subfolder.nativeFilePath)) ?? []
        #expect(afterFirst.isEmpty)

        // Second attempt times out after partial write: still clean.
        await #expect(throws: CommandTimedOut.self) {
            _ = try await gmail.attachment(messageID: "m1", attachmentID: "att-bad", name: "report.pdf")
        }
        #expect(!FileManager.default.fileExists(atPath: target.nativeFilePath))
        let afterSecond = (try? FileManager.default.contentsOfDirectory(atPath: subfolder.nativeFilePath)) ?? []
        #expect(afterSecond.isEmpty)

        // Third attempt succeeds, quarantines, and lands atomically.
        let url = try await gmail.attachment(messageID: "m1", attachmentID: "att-bad", name: "report.pdf")
        #expect(url == target)
        #expect(Quarantine.isMarked(url))
        #expect(try Data(contentsOf: url) == Data("complete-pdf".utf8))
        let afterThird = (try? FileManager.default.contentsOfDirectory(atPath: subfolder.nativeFilePath)) ?? []
        #expect(afterThird == ["report.pdf"])
    }

    static func replyRunner() -> FakeRunner {
        FakeRunner { args in
            if args.starts(with: ["gmail", "thread", "get"]) {
                return ok(Fixture.thread(id: "t5", messages: [
                    Fixture.message(id: "m1", thread: "t5", from: "Sam <sam@example.test>", to: "owner@example.test, kim@example.test",
                                    subject: "Lunch plans", ms: 1_795_000_000_000, plain: "Friday?"),
                ]))
            }
            return ok("{\"id\": \"sent1\"}")
        }
    }

    @Test func replyToTheSenderOnlyNamesThemAndDropsReplyAll() async throws {
        let runner = Self.replyRunner()
        _ = try await provider(runner).sendReply(threadID: "t5", body: "Hi", replyAll: false, attachments: [])
        #expect(runner.calls.last?.arguments == ["gmail", "send", "--reply-to-message-id=m1", "--to=sam@example.test", "--subject=Re: Lunch plans",
                                                 "--body-file=-"] + Self.tail)
    }

    /// Reply all names its people outright, worked out by the rule the pane shows them with. gog's own --reply-all is not used.
    @Test func replyAllNamesEveryoneItself() async throws {
        let runner = Self.replyRunner()
        _ = try await provider(runner).sendReply(threadID: "t5", body: "Hi", replyAll: true, attachments: [])
        let sent = try #require(runner.calls.last?.arguments)
        #expect(sent.starts(with: ["gmail", "send", "--reply-to-message-id=m1"]))
        #expect(!sent.contains("--reply-all"))
        #expect(sent.contains { $0.hasPrefix("--to=sam@example.test") })
        #expect(sent.contains("--subject=Re: Lunch plans") && sent.contains("--body-file=-"))
    }

    @Test func filesGoAsOneAttachFlagEachOnBothSendPaths() async throws {
        let files = [URL(fileURLWithPath: "/tmp/a b.pdf"), URL(fileURLWithPath: "/tmp/--to=x.png")]
        #if os(Windows)
        let expectedAttach = files.map { "--attach=\(GmailGogProvider.nativePath(for: $0))" }
        #else
        let expectedAttach = ["--attach=/tmp/a b.pdf", "--attach=/tmp/--to=x.png"]
        #endif
        let runner = Self.replyRunner()
        _ = try await provider(runner).sendReply(threadID: "t5", body: "Hi", replyAll: true, attachments: files)
        #expect(Array(runner.calls.last?.arguments.suffix(2 + Self.tail.count) ?? []) == expectedAttach + Self.tail)

        let fresh = FakeRunner { _ in ok("{\"id\": \"m9\"}") }
        _ = try await provider(fresh).sendNew(to: ["a@x.example"], cc: [], bcc: ["b@y.example", "c@z.example"], subject: "Files", body: "Hello", attachments: files)
        #expect(fresh.calls.last?.arguments == ["gmail", "send", "--to=a@x.example", "--bcc=b@y.example,c@z.example", "--subject=Files", "--body-file=-"]
            + expectedAttach + Self.tail)
    }
}

struct MailByHandParsingTests {
    @Test func gmailsImportantMarkOnAnyMessageIsKeptOnTheThread() throws {
        let raw = Fixture.thread(id: "t1", messages: [
            Fixture.message(id: "m1", thread: "t1", from: "sam@example.test", ms: 1_795_000_000_000, labels: ["INBOX"], plain: "a"),
            Fixture.message(id: "m2", thread: "t1", from: "sam@example.test", ms: 1_795_000_100_000, labels: ["INBOX", "IMPORTANT"], plain: "b"),
        ])
        #expect(try GmailParsing.build(thread: GmailParsing.decodeThread(raw), fallbackID: "t1", account: testAccount).isImportant)
        let plain = Fixture.thread(id: "t2", messages: [Fixture.message(id: "m1", thread: "t2", from: "sam@example.test", ms: 1_795_000_000_000, labels: ["INBOX"], plain: "a")])
        #expect(!(try GmailParsing.build(thread: GmailParsing.decodeThread(plain), fallbackID: "t2", account: testAccount)).isImportant)
    }

    @Test func starredLabelOnAnyMessageStarsTheThread() throws {
        let raw = Fixture.thread(id: "t1", messages: [
            Fixture.message(id: "m1", thread: "t1", from: "sam@example.test", ms: 1_795_000_000_000, labels: ["INBOX", "STARRED"], plain: "a"),
            Fixture.message(id: "m2", thread: "t1", from: "sam@example.test", ms: 1_795_000_100_000, labels: ["INBOX"], plain: "b"),
        ])
        let thread = try GmailParsing.build(thread: GmailParsing.decodeThread(raw), fallbackID: "t1", account: testAccount)
        #expect(thread.isStarred)
        let plain = Fixture.thread(id: "t2", messages: [Fixture.message(id: "m1", thread: "t2", from: "sam@example.test", ms: 1_795_000_000_000, plain: "a")])
        #expect(!(try GmailParsing.build(thread: GmailParsing.decodeThread(plain), fallbackID: "t2", account: testAccount)).isStarred)
    }

    @Test func attachmentsAreReadAndInlineImagesLeftOut() throws {
        var message = Fixture.message(id: "m1", thread: "t1", from: "maren@example.test", ms: 1_795_000_000_000, plain: "See attached")
        message["payload"] = [
            "mimeType": "multipart/mixed",
            "headers": (message["payload"] as! [String: Any])["headers"]!,
            "body": ["size": 0],
            "parts": [
                ["mimeType": "multipart/related", "body": ["size": 0], "parts": [
                    ["mimeType": "text/plain", "body": ["size": 12, "data": Fixture.b64("See attached")]],
                    ["mimeType": "image/png", "filename": "logo.png", "body": ["size": 2048, "attachmentId": "inline1"],
                     "headers": [Fixture.header("Content-ID", "<logo@x>"), Fixture.header("Content-Disposition", "inline; filename=logo.png")]],
                ]],
                ["mimeType": "application/pdf", "filename": "Signage proof v2.pdf", "body": ["size": 2_400_000, "attachmentId": "att1"],
                 "headers": [Fixture.header("Content-Disposition", "attachment; filename=\"Signage proof v2.pdf\"")]],
                ["mimeType": "image/jpeg", "filename": "Front.jpg", "body": ["size": 640_000, "attachmentId": "att2"],
                 "headers": [Fixture.header("Content-ID", "<front@x>"), Fixture.header("Content-Disposition", "attachment; filename=Front.jpg")]],
            ],
        ] as [String: Any]
        let thread = try GmailParsing.build(thread: GmailParsing.decodeThread(Fixture.thread(id: "t1", messages: [message])), fallbackID: "t1", account: testAccount)
        let files = thread.messages[0].attachments
        #expect(files == [
            MailAttachment(id: "att1", messageID: "m1", name: "Signage proof v2.pdf", size: 2_400_000, mimeType: "application/pdf"),
            MailAttachment(id: "att2", messageID: "m1", name: "Front.jpg", size: 640_000, mimeType: "image/jpeg"),
        ])
        #expect(thread.hasAttachments)
        #expect(thread.messages[0].bodyText == "See attached")
    }
}
