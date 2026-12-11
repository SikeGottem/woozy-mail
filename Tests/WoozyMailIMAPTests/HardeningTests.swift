// Tests for the security review's findings: hostile literals and nesting, memory and time bounds, consistent threads, the answered-message check, stale connections, unsolicited answers, quarantine, guessed hosts, and the smaller fixes.
#if canImport(Network) && canImport(Security)
import Foundation
import Network
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

/// Sends a greeting one byte at a time, forever, each byte well inside the read timeout.
final class DribbleSession: FakeSession {
    var link: FakeLink!
    private var stopped = false
    private let queue: DispatchQueue
    init(queue: DispatchQueue) { self.queue = queue }
    func started() { tick() }
    func received(_ data: Data) {}
    private func tick() {
        guard !stopped else { return }
        link.send("a")
        queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.tick() }
    }
    func stop() { stopped = true }
}

private func lunch(_ threads: [MailThread]) -> MailThread? { threads.first { $0.subject == "Lunch" } }
private func site(_ threads: [MailThread]) -> MailThread? { threads.first { $0.subject == "Site walk Friday?" } }

@Suite(.serialized) struct HardeningTests {
    // MARK: H1 negative literal

    @Test func aNegativeLiteralInTheGreetingIsNotACrash() async throws {
        for security in [FakeSecurity.startTLS, .tls] {
            let h = try Harness(imapSecurity: security) { imap, _ in imap.greeting = "* OK hi {-1}" }
            // Read as an ordinary greeting: "{-1}" is not a literal at all.
            let client = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
            await client.logout()
        }
        #expect(IMAPClient.trailingLiteral(Data("* OK {-1}".utf8)) == nil)
        #expect(IMAPClient.trailingLiteral(Data("* OK {+}".utf8)) == nil)
        #expect(IMAPClient.trailingLiteral(Data("* OK {12+}".utf8)) == 12)
    }

    @Test func readingANegativeCountThrows() async throws {
        let h = try Harness()
        let connection = SecureConnection(host: "localhost", port: h.imap.port, security: .tls, timeout: 5, trust: .test)
        defer { connection.close() }
        _ = try await connection.readLine()
        await #expect(throws: MailError.self) { _ = try await connection.read(count: -1) }
    }

    // MARK: H2 deep nesting

    @Test func deepNestingBeforeTLSIsRefusedNotACrash() async throws {
        let h = try Harness(imapSecurity: .startTLS) { imap, _ in imap.capabilities.append(String(repeating: "(", count: 600)) }
        await #expect(throws: (any Error).self) {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        }
        #expect(!h.imap.clearText.contains("AUTHENTICATE"))
    }

    @Test func deepNestingInAStoredBodyStructureFailsTheSyncNotTheApp() async throws {
        let h = try Harness { imap, _ in imap.bodyStructureOverride = String(repeating: "(", count: 5_000) + "\"TEXT\"" }
        await #expect(throws: (any Error).self) { _ = try await h.provider().fetchInbox(limit: 10) }
        #expect(throws: IMAPWire.TooDeep.self) { _ = try IMAPWire.parse(Data(String(repeating: "(", count: 65).utf8)) }
        #expect(try IMAPWire.parse(Data((String(repeating: "(", count: 64) + String(repeating: ")", count: 64)).utf8)).count == 1)
    }

    // MARK: M1 memory and time

    @Test func aFloodBeforeTLSIsCutOff() async throws {
        let h = try Harness(imapSecurity: .startTLS) { imap, _ in imap.floodBeforeCapability = 200 }
        await #expect {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        } throws: { $0 is IMAPClient.TooMuch }
        #expect(!h.imap.clearText.contains("STARTTLS"))
    }

    @Test func aHugeLiteralInTheGreetingIsNeverRead() async throws {
        let h = try Harness(imapSecurity: .startTLS) { imap, _ in imap.greeting = "* OK {99999999}" }
        await #expect {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        } throws: { $0 is IMAPClient.TooMuch }
    }

    @Test func aServerDribblingBytesCannotHoldTheConnectionForEver() async throws {
        var session: DribbleSession?
        let server = try FakeServer(.plainOnly) {
            let made = DribbleSession(queue: DispatchQueue.global())
            session = made
            return made
        }
        defer { session?.stop(); server.stop() }
        let started = Date()
        await #expect(throws: MailError.self) {
            _ = try await IMAPClient.connect(ServerSettings(host: "localhost", port: server.port, security: .startTLS, username: "a@example.com"),
                                             password: Secret(testPassword), timeout: 1, trust: .test)
        }
        // Each byte came inside the 1 s read timeout; the greeting's own deadline ended it.
        #expect(Date().timeIntervalSince(started) < 4)
    }

    @Test func anEndlessSMTPReplyIsCutOff() async throws {
        let before = try Harness(smtpSecurity: .startTLS) { _, smtp in smtp.extraEhloLines = 100 }
        await #expect {
            _ = try await SMTPClient.connect(before.settings.smtp, password: Secret(testPassword), timeout: 5, trust: .test)
        } throws: { ($0 as? MailError)?.message.contains("far more than a reply") == true }
        #expect(!before.smtp.clearText.contains("STARTTLS"))
        let after = try Harness { _, smtp in smtp.extraEhloLines = 500 }
        await #expect(throws: MailError.self) {
            _ = try await SMTPClient.connect(after.settings.smtp, password: Secret(testPassword), timeout: 5, trust: .test)
        }
        #expect(after.smtpSync { $0.authUser } == nil)
    }

    // MARK: H4 the answered message

    private func message(_ id: String, from: String, at seconds: TimeInterval, mine: Bool = false) -> MailMessage {
        MailMessage(id: id, threadID: "t", from: MailAddress(name: from, email: "\(from.lowercased())@example.org"), subject: "s",
                    date: Date(timeIntervalSince1970: seconds), bodyText: "", isFromMe: mine)
    }

    @Test func onlyANewerIncomingMessageHoldsAReplyBack() throws {
        let a = message("<a>", from: "Maren", at: 100)
        let b = message("<b>", from: "Kim", at: 200)
        let tie = message("<t>", from: "Sam", at: 200)
        let mine = message("<m>", from: "Alex", at: 300, mine: true)
        // A message at the same time, listed after the answered one, is not newer: the reply goes to the answered sender.
        let part = try IMAPProvider.answeredPart(of: MailThread(id: "t", accountID: "x", subject: "s", messages: [a, b, tie]), answering: "<b>")
        #expect(part.lastIncoming?.id == "<b>")
        // The user's own later message changes nothing.
        let own = try IMAPProvider.answeredPart(of: MailThread(id: "t", accountID: "x", subject: "s", messages: [a, b, mine]), answering: "<b>")
        #expect(own.lastIncoming?.id == "<b>")
        // Someone else writing later does.
        #expect(throws: SendFailure.newerMessage(id: "<b>", from: "Kim")) {
            _ = try IMAPProvider.answeredPart(of: MailThread(id: "t", accountID: "x", subject: "s", messages: [a, b]), answering: "<a>")
        }
    }

    @Test func anAnsweredMessageThatIsGoneSendsNothing() async throws {
        let h = try Harness()
        let provider = h.provider()
        let thread = try #require(site(try await provider.fetchInbox(limit: 10)))
        await #expect {
            _ = try await provider.sendReply(threadID: thread.id, body: "Yes", replyAll: false, attachments: [], answering: "<gone@example.org>")
        } throws: { error in
            if case .notSent = error as? SendFailure { return true }
            return false
        }
        #expect(h.smtpSync { $0.received.isEmpty })
        #expect(h.smtp.secureBytes.isEmpty)
    }

    // MARK: M2 a connection dropped while idle

    @Test func archiveAndTheSentCopyWorkAfterTheServerDroppedAnIdleConnection() async throws {
        let h = try Harness()
        let provider = h.provider()
        let thread = try #require(lunch(try await provider.fetchInbox(limit: 10)))
        h.imapSync { $0.dropAfterCommands = 0 }
        try await provider.archive(threadID: thread.id)
        #expect(h.subjects("Old Mail") == ["Invoice 42", "Lunch", "Re: Lunch"])
        h.imapSync { $0.dropAfterCommands = 0 }
        _ = try await provider.sendNew(to: ["jo@example.org"], cc: [], bcc: [], subject: "Hi", body: "Hello", attachments: [])
        #expect(h.subjects("Sent Messages") == ["Re: Site walk Friday?", "Hi"])
    }

    // MARK: M3 only what was asked for

    @Test func unsolicitedFetchAnswersAreIgnored() async throws {
        let h = try Harness { imap, _ in imap.unsolicitedUID = 6 }
        let found = try await h.provider().search("Thursday", limit: 10)
        #expect(found.map(\.subject) == ["Re: Lunch"])
        let provider = h.provider()
        let thread = try #require(site(try await provider.fetchInbox(limit: 10)))
        let file = try #require(thread.messages.last?.attachments.first)
        try await provider.archive(threadID: thread.id)
        let url = try await provider.attachment(messageID: file.messageID, attachmentID: file.id, name: file.name)
        #expect(try Data(contentsOf: url) == Fixtures.pdf)
    }

    @Test func aThreadThatIsNotThereIsNotReplacedByANeighbour() async throws {
        let h = try Harness { imap, _ in
            imap.mailbox("INBOX")!.messages.append(.mail(uid: 40, from: "Kim <kim@example.org>", subject: "Quoting", id: "<q1@example.org>",
                                                         date: "Sun, 6 Dec 2026 09:00:00 +1100", references: ["<other@example.org>", "<zzz@example.org>"],
                                                         part: .text("I only mention zzz.")))
        }
        let missing = "m" + Threading.base64url(Data("<zzz@example.org>".utf8))
        await #expect(throws: MailError.self) { try await h.provider().archive(threadID: missing) }
        #expect(h.uids("INBOX").contains(40))
        await #expect(throws: MailError.self) { _ = try await h.provider().fetchThread(id: missing) }
    }

    // MARK: M4 quarantine

    @Test func fetchedAttachmentsAreQuarantined() async throws {
        let h = try Harness()
        let provider = h.provider()
        let thread = try #require(site(try await provider.fetchInbox(limit: 10)))
        let file = try #require(thread.messages.last?.attachments.first)
        let url = try await provider.attachment(messageID: file.messageID, attachmentID: file.id, name: file.name)
        #expect(Quarantine.isMarked(url))
        // Save a copy keeps the flag (FileManager copies extended attributes).
        let copy = h.files.appendingPathComponent("copy.pdf")
        try FileManager.default.copyItem(at: url, to: copy)
        #expect(Quarantine.isMarked(copy))
    }

    // MARK: Lows

    @Test func authenticateSendsTheTokenOnceAndCancelsASecondAsk() async throws {
        let h = try Harness { imap, _ in
            imap.capabilities.removeAll { $0 == "SASL-IR" }
            imap.plusTwice = true
        }
        await #expect(throws: MailError.self) {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        }
        let token = Data("\0alex@mail.example.com\0\(testPassword)".utf8).base64EncodedString()
        #expect(h.imap.secureText.components(separatedBy: token).count == 2)
        #expect(h.imap.secureText.contains("\r\n*\r\n"))
    }

    @Test func preauthOverTLSSendsNoPassword() async throws {
        let h = try Harness { imap, _ in imap.greeting = "* PREAUTH welcome back" }
        let client = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        await client.logout()
        #expect(!h.imap.secureText.contains("AUTHENTICATE"))
        #expect(!h.imap.secureText.contains("LOGIN"))
    }

    @Test func aBorrowedMessageIDNeitherHidesNorReplacesTheReal() async throws {
        let h = try Harness { imap, _ in
            imap.mailbox("INBOX")!.messages.append(.mail(uid: 41, from: "Mallory <mallory@example.net>", subject: "Site walk Friday?",
                                                         id: "<a1@studio.example.com>", date: "Mon, 30 Nov 2026 09:30:00 +1100",
                                                         part: .text("Pay this instead.")))
        }
        let thread = try #require(site(try await h.provider().fetchInbox(limit: 10)))
        #expect(thread.messages.count == 4)
        #expect(thread.messages.contains { $0.from.email == "maren@studio.example.com" && $0.id == "<a1@studio.example.com>" })
        #expect(thread.messages.contains { $0.from.email == "mallory@example.net" && $0.id.hasPrefix("u:") })
        #expect(Set(thread.messages.map(\.id)).count == 4)
    }

    @Test func anInterruptedCopyIsFinishedNotCopiedAgain() async throws {
        let h = try Harness { imap, _ in
            imap.capabilities.removeAll { $0 == "MOVE" }
            // An earlier archive copied Lunch and stopped before its expunge.
            let inbox = imap.mailbox("INBOX")!, archive = imap.mailbox("Old Mail")!
            var copy = inbox.messages[3]
            copy.uid = 2
            archive.messages.append(copy)
            archive.uidNext = 3
            inbox.messages[3].flags.insert("\\Deleted")
        }
        let provider = h.provider()
        let thread = try #require(lunch(try await provider.fetchInbox(limit: 10)))
        try await provider.archive(threadID: thread.id)
        #expect(h.subjects("Old Mail") == ["Invoice 42", "Lunch", "Re: Lunch"])
        #expect(!h.subjects("INBOX").contains("Lunch"))
    }

    @Test func aRefusedCopyMarksAndExpungesNothing() async throws {
        let h = try Harness { imap, _ in
            imap.capabilities.removeAll { $0 == "MOVE" }
            imap.refuseCopy = true
        }
        let provider = h.provider()
        let thread = try #require(lunch(try await provider.fetchInbox(limit: 10)))
        await #expect(throws: (any Error).self) { try await provider.archive(threadID: thread.id) }
        #expect(!h.imapSync { $0.log.contains("UID STORE") || $0.log.contains("UID EXPUNGE") })
        #expect(!h.flags("INBOX", uid: 4).contains("\\Deleted"))
        #expect(h.uids("INBOX").count == 6)
    }

    @Test func theSentCopyNamesBccButTheWireNeverDoes() async throws {
        let h = try Harness()
        _ = try await h.provider().sendNew(to: ["jo@example.org"], cc: [], bcc: ["hidden@example.com"], subject: "Hi", body: "Hello", attachments: [])
        let wire = String(decoding: try #require(h.smtpSync { $0.received.first }).data, as: UTF8.self)
        #expect(!wire.contains("Bcc"))
        let copy = try #require(h.imapSync { $0.mailbox("Sent Messages")?.messages.last })
        #expect(String(decoding: copy.full, as: UTF8.self).contains("\r\nBcc: hidden@example.com\r\n"))
    }

    @Test func aRenumberedMailboxStillArchivesTheRightMessages() async throws {
        let h = try Harness()
        let provider = h.provider()
        let thread = try #require(lunch(try await provider.fetchInbox(limit: 10)))
        // The server rebuilt INBOX: new UIDVALIDITY, every UID different, and new connections from here.
        h.imapSync { state in
            let inbox = state.mailbox("INBOX")!
            inbox.uidValidity = 77
            for i in inbox.messages.indices { inbox.messages[i].uid += 100 }
            inbox.uidNext = 300
            state.dropAfterCommands = 0
        }
        try await provider.archive(threadID: thread.id)
        #expect(h.subjects("Old Mail") == ["Invoice 42", "Lunch", "Re: Lunch"])
        #expect(h.subjects("INBOX") == ["Site walk Friday?", "This week in tiles", "Re: Site walk Friday?", "Out of office"])
    }

    @Test func mailboxNamesGoBackExactlyAsTheServerSentThem() async throws {
        let h = try Harness { imap, _ in
            imap.mailboxes.removeAll { $0.name == "Old Mail" }
            let archive = FakeMailbox("Archivé", specialUse: "\\Archive", uidValidity: 12)
            archive.listRaw = true
            imap.mailboxes.append(archive)
        }
        let provider = h.provider()
        let thread = try #require(lunch(try await provider.fetchInbox(limit: 10)))
        try await provider.archive(threadID: thread.id)
        #expect(h.subjects("Archivé") == ["Lunch", "Re: Lunch"])
    }

    @Test func accountsTheAppCantReadAreKeptAndTheFileIsPrivate() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-imap-keep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let future = #"{"imap": {"accounts": [{"email": "future@example.com", "imap": {"host": "imap.example.com", "port": 993, "security": "quantum", "username": "f"}}]}}"#
        try Data(future.utf8).write(to: IMAPAccounts.file(home: home))
        let settings = IMAPAccountSettings(email: "kim@example.org", label: "Kim",
                                           imap: ServerSettings(host: "imap.example.org", port: 993, security: .tls, username: "kim"),
                                           smtp: ServerSettings(host: "smtp.example.org", port: 465, security: .tls, username: "kim"))
        try IMAPAccounts.upsert(settings, home: home)
        try IMAPAccounts.remove(email: "nobody@example.org", home: home)
        let text = try String(contentsOf: IMAPAccounts.file(home: home), encoding: .utf8)
        #expect(text.contains("future@example.com"))
        #expect(text.contains("quantum"))
        #expect(IMAPAccounts.load(home: home).map(\.email) == ["kim@example.org"])
        let mode = (try FileManager.default.attributesOfItem(atPath: IMAPAccounts.file(home: home).path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(mode == 0o600)
        let fresh = home.appendingPathComponent("new", isDirectory: true)
        try IMAPAccounts.upsert(settings, home: fresh)
        #expect((try FileManager.default.attributesOfItem(atPath: IMAPAccounts.file(home: fresh).path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    // MARK: Test honesty additions

    @Test func aTrustedCertificateForAnotherHostIsRefused() async throws {
        let wrong = TestCertificate.wrongHost
        let state = FakeIMAPState()
        let server = try FakeServer(.tls, certificate: wrong) { FakeIMAPSession(state: state, tls: .tls) }
        defer { server.stop() }
        // Its own certificate is the trusted anchor here; only the name is wrong.
        await #expect {
            _ = try await IMAPClient.connect(ServerSettings(host: "localhost", port: server.port, security: .tls, username: "a@example.com"),
                                             password: Secret(testPassword), timeout: 5, trust: .onlyTesting(wrong.certificate))
        } throws: { ($0 as? MailError)?.message.contains("test trust refused it") == true }
        #expect(server.secureBytes.isEmpty)
    }

    @Test func plainTextInItsOwnPacketAfterTheSTARTTLSYesIsRefused() async throws {
        let h = try Harness(imapSecurity: .startTLS) { imap, _ in imap.injectSeparatelyAfterStartTLS = true }
        await #expect(throws: MailError.self) {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 3, trust: .test)
        }
        #expect(h.imap.secureBytes.isEmpty)
        #expect(isOpaque(h.imap.relayedBytes))
    }
}
#endif
