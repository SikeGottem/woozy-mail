// Runs IMAPProvider end to end against the fake IMAP and SMTP servers: inbox threads with Sent joined in, cleaning, flags, archive and unarchive, search, attachments, and sending with the exact bytes checked.
#if canImport(Network) && canImport(Security)
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

@Suite(.serialized) struct ProviderTests {
    private func thread(_ threads: [MailThread], _ subject: String) -> MailThread? {
        threads.first { Threading.normalisedSubject($0.subject) == Threading.normalisedSubject(subject) }
    }

    @Test func inboxThreadsJoinSentRepliesAndReadCleanly() async throws {
        let h = try Harness()
        let threads = try await h.provider().fetchInbox(limit: 10)
        #expect(threads.count == 4)
        // Newest first.
        #expect(threads.first?.subject == "Out of office")

        let site = try #require(thread(threads, "Site walk Friday?"))
        #expect(site.messages.map(\.id) == ["<a1@studio.example.com>", "<a2@mail.example.com>", "<a3@studio.example.com>"])
        #expect(site.messages.map(\.isFromMe) == [false, true, false])
        #expect(site.isUnread)
        #expect(!site.isBulk)
        #expect(site.webURL == nil)
        // The quoted earlier reply is cut, as the Gmail cleaner does.
        let last = try #require(site.messages.last)
        #expect(last.bodyText.hasPrefix("Great, see you then. Plan attached."))
        #expect(!last.bodyText.contains("Friday at 10 works"))
        #expect(last.attachments.count == 1)
        #expect(last.attachments.first?.name == "plan.pdf")
        #expect(last.attachments.first?.mimeType == "application/pdf")
        #expect(last.from.name == "Maren Holt")

        let news = try #require(thread(threads, "This week in tiles"))
        #expect(news.isBulk)
        #expect(news.messages.first?.isAutomated == true)
        #expect(news.messages.first?.bodyText == "Tiles are back.")
        #expect(news.messages.first?.bodyHTML?.contains("<b>back</b>") == true)
        #expect(!news.isUnread)

        // No References at all: grouped by subject and the same people.
        let lunch = try #require(thread(threads, "Lunch"))
        #expect(lunch.messages.count == 2)
        #expect(lunch.isUnread)

        let away = try #require(thread(threads, "Out of office"))
        #expect(away.messages.first?.isAutomated == true)
        #expect(!away.isBulk)

        // Reading never marks anything read on the server.
        #expect(!h.flags("INBOX", uid: 3).contains("\\Seen"))
        #expect(!h.flags("INBOX", uid: 5).contains("\\Seen"))
        #expect(!h.imap.secureText.contains("BODY["))
        #expect(!h.imapSync { $0.log.contains("SELECT") })
    }

    @Test func threadIDsStayTheSameAcrossSyncsLaunchesAndMoves() async throws {
        let h = try Harness()
        let first = try await h.provider().fetchInbox(limit: 10)
        let site = try #require(thread(first, "Site walk Friday?"))
        // A new launch: nothing cached.
        let again = try await h.provider().fetchInbox(limit: 10)
        #expect(Set(again.map(\.id)) == Set(first.map(\.id)))
        let fetched = try await h.provider().fetchThread(id: site.id)
        #expect(fetched.messages.map(\.id) == site.messages.map(\.id))
        // Archived, it is still the same thread.
        let fresh = h.provider()
        try await fresh.archive(threadID: site.id)
        let moved = try await h.provider().fetchThread(id: site.id)
        #expect(moved.id == site.id)
        #expect(moved.messages.map(\.id) == site.messages.map(\.id))
    }

    @Test func whatIsShownIsWhatIsActedOnEvenWhenTheServerThreadsBySubject() async throws {
        // A server whose THREAD answer joins Jo's lunch thread with Sam's out-of-office (RFC 5256 allows subject merging).
        let h = try Harness { imap, _ in
            imap.capabilities.append("THREAD=REFERENCES")
            imap.threadGroups = [[1, 3], [2], [4, 5, 6]]
            imap.mailbox("INBOX")!.messages[5].flags = []
        }
        // Sent after the mail it answers, as a real reply is.
        let provider = h.provider(now: Date(timeIntervalSince1970: 1_797_000_000))
        let shown = try #require(thread(try await provider.fetchInbox(limit: 10), "Lunch"))
        #expect(!h.imapSync { $0.log.contains("UID THREAD") })
        #expect(shown.messages.map(\.id) == ["<b1@example.org>", "<b2@example.org>"])
        // fetchThread agrees with the inbox.
        let opened = try await provider.fetchThread(id: shown.id)
        #expect(opened.messages.map(\.id) == shown.messages.map(\.id))
        // A reply to what was shown goes to Jo, not Sam, and is not held back.
        _ = try await provider.sendReply(threadID: shown.id, body: "Thursday works.", replyAll: false, attachments: [],
                                         answering: try #require(shown.lastIncoming?.id))
        #expect(h.smtpSync { $0.received.first?.recipients } == ["jo@example.org"])
        // Mark read and archive touch exactly those two messages.
        try await provider.markRead(threadID: shown.id)
        #expect(h.flags("INBOX", uid: 5).contains("\\Seen"))
        #expect(!h.flags("INBOX", uid: 6).contains("\\Seen"))
        try await provider.archive(threadID: shown.id)
        #expect(h.subjects("Old Mail") == ["Invoice 42", "Lunch", "Re: Lunch"])
        #expect(h.subjects("INBOX").contains("Out of office"))
    }

    @Test func readUnreadAndStarAreFlags() async throws {
        let h = try Harness()
        let provider = h.provider()
        let site = try #require(thread(try await provider.fetchInbox(limit: 10), "Site walk Friday?"))
        try await provider.markRead(threadID: site.id)
        #expect(h.flags("INBOX", uid: 1).contains("\\Seen"))
        #expect(h.flags("INBOX", uid: 3).contains("\\Seen"))
        try await provider.markUnread(threadID: site.id)
        #expect(!h.flags("INBOX", uid: 3).contains("\\Seen"))
        #expect(h.flags("INBOX", uid: 1).contains("\\Seen"))
        try await provider.setStarred(threadID: site.id, true)
        #expect(h.flags("INBOX", uid: 3).contains("\\Flagged"))
        let starred = try await provider.fetchThread(id: site.id)
        #expect(starred.isStarred)
        try await provider.setStarred(threadID: site.id, false)
        #expect(!h.flags("INBOX", uid: 3).contains("\\Flagged"))
        // The other threads were never touched.
        #expect(!h.flags("INBOX", uid: 5).contains("\\Seen"))
        // The Sent copy was not flagged or moved.
        #expect(h.uids("Sent Messages") == [1])
    }

    @Test func aThreadGroupedBySubjectKeepsAllItsMessagesThroughChanges() async throws {
        let h = try Harness()
        let provider = h.provider()
        let lunch = try #require(thread(try await provider.fetchInbox(limit: 10), "Lunch"))
        try await provider.markRead(threadID: lunch.id)
        try await provider.markRead(threadID: lunch.id)
        #expect(h.flags("INBOX", uid: 5).contains("\\Seen"))
        #expect(try await provider.fetchThread(id: lunch.id).messages.count == 2)
        try await provider.archive(threadID: lunch.id)
        #expect(h.subjects("Old Mail") == ["Invoice 42", "Lunch", "Re: Lunch"])
        try await provider.unarchive(threadID: lunch.id)
        #expect(h.subjects("Old Mail") == ["Invoice 42"])
    }

    @Test func archiveMovesToTheSpecialUseArchiveAndBack() async throws {
        let h = try Harness()
        let provider = h.provider()
        let site = try #require(thread(try await provider.fetchInbox(limit: 10), "Site walk Friday?"))
        try await provider.archive(threadID: site.id)
        #expect(h.subjects("INBOX") == ["This week in tiles", "Lunch", "Re: Lunch", "Out of office"])
        #expect(h.subjects("Old Mail") == ["Invoice 42", "Site walk Friday?", "Re: Site walk Friday?"])
        #expect(h.subjects("Sent Messages") == ["Re: Site walk Friday?"])
        #expect(!(try await provider.fetchInbox(limit: 10)).contains { $0.id == site.id })

        try await provider.unarchive(threadID: site.id)
        #expect(h.subjects("Old Mail") == ["Invoice 42"])
        #expect(h.subjects("INBOX").filter { $0.contains("Site walk") }.count == 2)
        #expect(try await provider.fetchInbox(limit: 10).contains { $0.id == site.id })
        #expect(h.imapSync { $0.log.contains("UID MOVE") })
        #expect(!h.imapSync { $0.log.contains("EXPUNGE") })
    }

    @Test func withoutMOVEOnlyTheMovedCopyIsExpunged() async throws {
        let h = try Harness { imap, _ in
            imap.capabilities.removeAll { $0 == "MOVE" }
            // Another mail app marked this one deleted and left it: it must survive the archive.
            imap.mailbox("INBOX")!.messages[1].flags.insert("\\Deleted")
        }
        let provider = h.provider()
        let lunch = try #require(thread(try await provider.fetchInbox(limit: 10), "Lunch"))
        try await provider.archive(threadID: lunch.id)
        #expect(h.subjects("INBOX") == ["Site walk Friday?", "This week in tiles", "Re: Site walk Friday?", "Out of office"])
        #expect(h.subjects("Old Mail") == ["Invoice 42", "Lunch", "Re: Lunch"])
        #expect(h.imapSync { $0.log.contains("UID EXPUNGE") })
        #expect(!h.imapSync { $0.log.contains("EXPUNGE") })
    }

    @Test func withNeitherMOVENorUIDPLUSNothingIsMoved() async throws {
        let h = try Harness { imap, _ in imap.capabilities.removeAll { $0 == "MOVE" || $0 == "UIDPLUS" } }
        let provider = h.provider()
        let lunch = try #require(thread(try await provider.fetchInbox(limit: 10), "Lunch"))
        await #expect(throws: MailError.self) { try await provider.archive(threadID: lunch.id) }
        #expect(h.uids("INBOX").count == 6)
        #expect(h.subjects("Old Mail") == ["Invoice 42"])
        #expect(!h.imapSync { $0.log.contains("EXPUNGE") || $0.log.contains("UID EXPUNGE") || $0.log.contains("UID COPY") })
    }

    @Test func anArchiveMailboxIsMadeOnlyWhenThereIsNone() async throws {
        let h = try Harness { imap, _ in imap.mailboxes.removeAll { $0.name == "Old Mail" } }
        let provider = h.provider()
        let lunch = try #require(thread(try await provider.fetchInbox(limit: 10), "Lunch"))
        try await provider.archive(threadID: lunch.id)
        #expect(h.subjects("Archive") == ["Lunch", "Re: Lunch"])
        #expect(h.imapSync { $0.log.filter { $0 == "CREATE" }.count } == 1)
    }

    @Test func searchFindsArchivedMailAndWholeConversations() async throws {
        let h = try Harness()
        let found = try await h.provider().search("invoice", limit: 10)
        #expect(found.map(\.subject) == ["Invoice 42"])
        // A hit on one message brings the whole conversation, Sent included.
        let site = try await h.provider().search("plan attached", limit: 10)
        #expect(site.count == 1)
        #expect(site.first?.messages.count == 3)
        #expect(try await h.provider().search("nothing like this", limit: 10).isEmpty)
        #expect(try await h.provider().search("   ", limit: 10).isEmpty)
    }

    @Test func searchArrivesInBatchesNewestFirst() async throws {
        let h = try Harness { imap, _ in
            let inbox = imap.mailbox("INBOX")!
            for n in 0..<15 {
                inbox.messages.append(.mail(uid: 100 + n, from: "Tile Shop <shop@tiles.example.com>", subject: "Order \(n)", id: "<o\(n)@tiles.example.com>",
                                            date: "Sun, 6 Dec 2026 \(String(format: "%02d", 8 + n % 10)):\(String(format: "%02d", n)):00 +1100",
                                            part: .text("Your grout order \(n) shipped.")))
            }
            inbox.uidNext = 200
        }
        var batches: [[MailThread]] = []
        for try await batch in h.provider().searchProgressively("grout", limit: 30) { batches.append(batch) }
        #expect(batches.map(\.count) == [12, 3])
        let dates = batches.flatMap { $0 }.map(\.lastDate)
        #expect(dates == dates.sorted(by: >))
    }

    @Test func nonASCIISearchGoesAsALiteral() async throws {
        let h = try Harness { imap, _ in
            imap.mailbox("INBOX")!.messages.append(.mail(uid: 50, from: "Zoë <zoe@example.org>", subject: "Café", id: "<z1@example.org>",
                                                         date: "Sun, 6 Dec 2026 09:00:00 +1100", part: .text("Meet at the café?")))
        }
        let found = try await h.provider().search("café", limit: 5)
        #expect(found.map(\.subject) == ["Café"])
        #expect(h.imap.secureText.contains("UID SEARCH CHARSET UTF-8 TEXT {"))
    }

    @Test func attachmentsAreFetchedOnClickByTheirSection() async throws {
        let h = try Harness()
        let provider = h.provider()
        let site = try #require(thread(try await provider.fetchInbox(limit: 10), "Site walk Friday?"))
        // Only the text was read; the file is not fetched until it is clicked.
        let bodyFetchLines = h.imap.secureText.components(separatedBy: "\r\n").filter { $0.contains("UID FETCH ") && $0.contains("BODY.PEEK[") }
        let uid3Fetches = bodyFetchLines.filter { line in
            guard let range = line.range(of: "UID FETCH "),
                  let space = line[range.upperBound...].firstIndex(of: " ") else { return false }
            let uids = line[range.upperBound..<space].split(separator: ",").map(String.init)
            return uids.contains("3")
        }
        #expect(uid3Fetches.contains { $0.contains("BODY.PEEK[1]") })
        #expect(!uid3Fetches.contains { $0.contains("BODY.PEEK[2]") })
        let file = try #require(site.messages.last?.attachments.first)
        let url = try await provider.attachment(messageID: file.messageID, attachmentID: file.id, name: file.name)
        #expect(try Data(contentsOf: url) == Fixtures.pdf)
        #expect(url.lastPathComponent == "plan.pdf")
        #expect(h.imap.secureText.contains("UID FETCH 3 (UID BODY.PEEK[2])"))
        // After it moves, it is found again by its Message-ID.
        try await provider.archive(threadID: site.id)
        let elsewhere = h.files.appendingPathComponent("again", isDirectory: true)
        let other = IMAPProvider(settings: h.settings, passwords: h.passwords, trust: .test, timeout: 5, files: elsewhere)
        let again = try await other.attachment(messageID: file.messageID, attachmentID: file.id, name: file.name)
        #expect(try Data(contentsOf: again) == Fixtures.pdf)
    }

    // MARK: Sending

    @Test func aReplyGoesOutWithTheExactBytesAndACopyInSent() async throws {
        let h = try Harness()
        let provider = h.provider()
        let site = try #require(thread(try await provider.fetchInbox(limit: 10), "Site walk Friday?"))
        let id = try await provider.sendReply(threadID: site.id, body: "Thanks Maren.\n.hidden\nSee you Friday — ok", replyAll: false,
                                              attachments: [], answering: "<a3@studio.example.com>")
        #expect(id == "<sent-1@mail.example.com>")
        let message = [
            "Date: Mon, 30 Nov 2026 11:53:20 +1100",
            "From: \"Alex Chen\" <alex@mail.example.com>",
            "To: \"Maren Holt\" <maren@studio.example.com>",
            "Subject: Re: Site walk Friday?",
            "Message-ID: <sent-1@mail.example.com>",
            "In-Reply-To: <a3@studio.example.com>",
            "References: <a1@studio.example.com> <a2@mail.example.com>",
            " <a3@studio.example.com>",
            "MIME-Version: 1.0",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Transfer-Encoding: quoted-printable",
            "",
            "Thanks Maren.",
            ".hidden",
            "See you Friday =E2=80=94 ok",
        ].joined(separator: "\r\n") + "\r\n"
        let received = try #require(h.smtpSync { $0.received.first })
        #expect(received.from == "alex@mail.example.com")
        #expect(received.recipients == ["maren@studio.example.com"])
        // On the wire the line starting with "." is doubled (dot-stuffing).
        #expect(String(decoding: received.data, as: UTF8.self) == message.replacingOccurrences(of: "\r\n.hidden", with: "\r\n..hidden"))
        let copy = try #require(h.imapSync { $0.mailbox("Sent Messages")?.messages.last })
        #expect(String(decoding: copy.full, as: UTF8.self) == message)
        #expect(copy.flags == ["\\Seen"])
    }

    @Test func aNewerMessageHoldsTheReplyBack() async throws {
        let h = try Harness()
        let provider = h.provider()
        let site = try #require(thread(try await provider.fetchInbox(limit: 10), "Site walk Friday?"))
        await #expect(throws: SendFailure.newerMessage(id: "<a3@studio.example.com>", from: "Maren Holt")) {
            _ = try await provider.sendReply(threadID: site.id, body: "Yes", replyAll: true, attachments: [], answering: "<a1@studio.example.com>")
        }
        #expect(h.smtpSync { $0.received.isEmpty })
        #expect(h.smtp.clearBytes.isEmpty && h.smtp.secureBytes.isEmpty)
    }

    @Test func aNewEmailWithBccAndAFile() async throws {
        let h = try Harness()
        let file = h.files.appendingPathComponent("notes.txt")
        try FileManager.default.createDirectory(at: h.files, withIntermediateDirectories: true)
        try Data("tile notes".utf8).write(to: file)
        _ = try await h.provider().sendNew(to: ["jo@example.org"], cc: ["sam@example.net"], bcc: ["hidden@example.com"],
                                           subject: "Café plans ☕", body: "See attached.", attachments: [file])
        let message = [
            "Date: Mon, 30 Nov 2026 11:53:20 +1100",
            "From: \"Alex Chen\" <alex@mail.example.com>",
            "To: jo@example.org",
            "Cc: sam@example.net",
            "Subject: =?UTF-8?B?Q2Fmw6kgcGxhbnMg4piV?=",
            "Message-ID: <sent-1@mail.example.com>",
            "MIME-Version: 1.0",
            "Content-Type: multipart/mixed; boundary=\"=_woozy_TEST\"",
            "",
            "This is a multi-part message in MIME format.",
            "--=_woozy_TEST",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Transfer-Encoding: quoted-printable",
            "",
            "See attached.",
            "--=_woozy_TEST",
            "Content-Type: text/plain; name=\"notes.txt\"",
            "Content-Disposition: attachment; filename=\"notes.txt\"",
            "Content-Transfer-Encoding: base64",
            "",
            "dGlsZSBub3Rlcw==",
            "--=_woozy_TEST--",
        ].joined(separator: "\r\n") + "\r\n"
        let received = try #require(h.smtpSync { $0.received.first })
        #expect(received.recipients == ["jo@example.org", "sam@example.net", "hidden@example.com"])
        #expect(String(decoding: received.data, as: UTF8.self) == message)
        #expect(!String(decoding: received.data, as: UTF8.self).contains("hidden@example.com"))
    }

    @Test func aRefusedRecipientIsNotSent() async throws {
        let h = try Harness { _, smtp in smtp.refuseRecipient = "nobody@example.org" }
        await #expect {
            _ = try await h.provider().sendNew(to: ["nobody@example.org"], cc: [], bcc: [], subject: "Hi", body: "Hello", attachments: [])
        } throws: { error in
            if case .notSent(let why) = error as? SendFailure { return why.contains("wouldn't send to nobody@example.org") }
            return false
        }
        #expect(h.smtpSync { $0.received.isEmpty })
        #expect(h.imapSync { $0.mailbox("Sent Messages")?.messages.count } == 1)
    }

    @Test func noAnswerAfterTheDataMeansItMayHaveGone() async throws {
        let h = try Harness { _, smtp in smtp.vanishAfterData = true }
        await #expect {
            _ = try await h.provider().sendNew(to: ["jo@example.org"], cc: [], bcc: [], subject: "Hi", body: "Hello", attachments: [])
        } throws: { error in
            if case .unknown = error as? SendFailure { return true }
            return false
        }
        // Handed over once, never again.
        #expect(h.smtpSync { $0.received.count } == 1)
    }

    @Test func aHeaderCannotBeInjected() async throws {
        let h = try Harness()
        await #expect(throws: SendFailure.self) {
            _ = try await h.provider().sendNew(to: ["jo@example.org>\r\nRCPT TO:<x@example.com"], cc: [], bcc: [], subject: "Hi",
                                               body: "Hello", attachments: [])
        }
        _ = try await h.provider().sendNew(to: ["jo@example.org"], cc: [], bcc: [], subject: "Hi\r\nBcc: x@example.com", body: "Hello", attachments: [])
        let data = String(decoding: try #require(h.smtpSync { $0.received.first }).data, as: UTF8.self)
        #expect(data.contains("Subject: Hi Bcc: x@example.com\r\n"))
        #expect(!data.contains("\r\nBcc:"))
    }

    @Test func theTestButtonSignsInToBothAndSendsNothing() async throws {
        let h = try Harness(imapSecurity: .startTLS, smtpSecurity: .startTLS)
        try await IMAPProvider.test(settings: h.settings, password: testPassword, trust: .test, timeout: 5)
        #expect(h.smtpSync { $0.received.isEmpty })
        // Refused by the server, not merely unanswered.
        await #expect {
            try await IMAPProvider.test(settings: h.settings, password: "wrong", trust: .test, timeout: 5)
        } throws: { ($0 as? MailError)?.noAnswer == false }
        // The app's own Test uses the system trust store, so this made-up certificate is refused.
        await #expect { try await IMAPProvider.test(settings: h.settings, password: testPassword) } throws: { untrusted($0) }
    }
}
#endif
