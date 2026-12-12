// Tests for the second security review: no mail lost to a look-alike copy, one bad message not stopping the inbox, own copies shown once, drifted thread ids, big sends on slow links, bounded searches, and unsolicited answers in a thread lookup.
#if canImport(Network) && canImport(Security)
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

private func lunch(_ threads: [MailThread]) -> MailThread? { threads.first { $0.subject == "Lunch" } }
private func site(_ threads: [MailThread]) -> MailThread? { threads.first { $0.subject == "Site walk Friday?" } }

@Suite(.serialized) struct SecondReviewTests {
    // MARK: N1

    @Test func anUnrelatedMessageWithTheSameIDInArchiveIsNotTakenAsTheCopy() async throws {
        let h = try Harness { imap, _ in
            imap.capabilities.removeAll { $0 == "MOVE" }
            // A different message carrying Lunch's Message-ID (a list copy, a borrowed id): other sender, size and time.
            var impostor = FakeMessage.mail(uid: 2, from: "List <list@lists.example.net>", subject: "[list] Lunch", id: "<b1@example.org>",
                                            date: "Mon, 2 Nov 2026 09:00:00 +1100", part: .text("A digest that quotes something else entirely."))
            impostor.internalDate = "02-Nov-2026 09:00:00 +1100"
            let archive = imap.mailbox("Old Mail")!
            archive.messages.append(impostor)
            archive.uidNext = 3
        }
        let provider = h.provider()
        let thread = try #require(lunch(try await provider.fetchInbox(limit: 10)))
        try await provider.archive(threadID: thread.id)
        // Jo's own "Lunch" was copied, not assumed copied: it is in Archive beside the look-alike, and nothing is lost.
        let archived = h.imapSync { state in (state.mailbox("Old Mail")?.messages ?? []).map { MailHeaders($0.full).first("From") ?? "" } }
        #expect(archived.filter { $0.contains("jo@example.org") }.count == 2)
        #expect(archived.contains { $0.contains("list@lists.example.net") })
        #expect(!h.subjects("INBOX").contains("Lunch"))
    }

    // MARK: N2

    @Test func oneTooDeepMessageLeavesTheRestOfTheInboxLoading() async throws {
        let h = try Harness { imap, _ in
            imap.mailbox("INBOX")!.messages[3].bodyStructureOverride = String(repeating: "(", count: 5_000) + "\"TEXT\""
        }
        try await expectOnlyLunchFails(h)
    }

    @Test func oneHugeStructureLeavesTheRestOfTheInboxLoading() async throws {
        let h = try Harness { imap, _ in
            imap.mailbox("INBOX")!.messages[3].bodyStructureOverride =
                "(\"TEXT\" \"PLAIN\" (\"X\" \"" + String(repeating: "a", count: 1_200_000) + "\") NIL NIL \"7BIT\" 5 1 NIL NIL NIL NIL)"
        }
        try await expectOnlyLunchFails(h)
        // The connection stayed in step: the next sync on the same provider still works.
    }

    private func expectOnlyLunchFails(_ h: Harness) async throws {
        let provider = h.provider()
        var partial: PartialInboxFetch?
        do { _ = try await provider.fetchInbox(limit: 10) } catch let error as PartialInboxFetch { partial = error }
        let result = try #require(partial)
        // Every other thread arrived; the one holding the bad message is named, so it is kept as it was, never archived.
        #expect(Set(result.threads.map(\.subject)) == ["Site walk Friday?", "This week in tiles", "Out of office"])
        #expect(result.failedThreadIDs.count == 1)
        #expect(result.failedThreadIDs.first.flatMap(Threading.root(ofThreadID:)) == "<b1@example.org>")
        do { _ = try await provider.fetchInbox(limit: 10) } catch let error as PartialInboxFetch { #expect(error.threads.count == 3) }
    }

    // MARK: N3

    @Test func aReplyInBothSentAndInboxShowsOnce() async throws {
        let h = try Harness { imap, _ in
            // Alex cc'd themselves: the same reply arrived in the Inbox too.
            let echo = FakeMessage.mail(uid: 30, from: "Alex Chen <alex@mail.example.com>", to: "Maren Holt <maren@studio.example.com>",
                                        subject: "Re: Site walk Friday?", id: "<a2@mail.example.com>", date: "Tue, 1 Dec 2026 10:00:00 +1100",
                                        inReplyTo: "<a1@studio.example.com>", references: ["<a1@studio.example.com>"], flags: ["\\Seen"],
                                        part: .text("Friday at 10 works."))
            imap.mailbox("INBOX")!.messages.insert(echo, at: 1)
        }
        let thread = try #require(site(try await h.provider().fetchInbox(limit: 10)))
        #expect(thread.messages.map(\.id) == ["<a1@studio.example.com>", "<a2@mail.example.com>", "<a3@studio.example.com>"])
    }

    // MARK: N4

    @Test func archiveStillWorksAfterTheThreadIDDrifts() async throws {
        let h = try Harness()
        let provider = h.provider()
        let thread = try #require(lunch(try await provider.fetchInbox(limit: 10)))
        // A reply arrives dated before the first message and naming another root first: the group's id is now different.
        h.imapSync { state in
            state.mailbox("INBOX")!.messages.append(.mail(uid: 60, from: "Jo Park <jo@example.org>", subject: "Re: Lunch", id: "<b0@example.org>",
                                                          date: "Tue, 1 Dec 2026 12:00:00 +1100",
                                                          references: ["<early@example.org>", "<b1@example.org>"], part: .text("Or Friday?")))
        }
        try await provider.archive(threadID: thread.id)
        #expect(!h.subjects("INBOX").contains("Lunch"))
        #expect(h.subjects("Old Mail").filter { $0.contains("Lunch") }.count == 3)
    }

    // MARK: N5

    @Test func aBigMessageOnASlowLinkStillGoes() async throws {
        // Ten seconds of backpressure over the first 8 MiB. Let the tail drain normally so the
        // test measures continued write progress independently of the wait for the final SMTP reply.
        let h = try Harness { _, smtp in smtp.dataPacing = .init(pauses: 8, secondsPerMiB: 1.25) }
        let writeTimeout: TimeInterval = 8
        let client = try await SMTPClient.connect(h.settings.smtp, password: Secret(testPassword), timeout: writeTimeout, trust: .test)
        let body = Data(String(repeating: String(repeating: "x", count: 998) + "\r\n", count: 16_000).utf8)
        let message = Data("Subject: big\r\n\r\n".utf8) + body
        let clock = ContinuousClock()
        let started = clock.now
        try await client.send(from: "alex@mail.example.com", recipients: ["jo@example.org"], message: message)
        let elapsed = clock.now - started
        await client.quit()
        #expect(elapsed > .seconds(writeTimeout), "the complete transfer outlives one write deadline because steady progress resets it")
        #expect(h.smtpSync { $0.received.count } == 1)
        #expect(h.smtpSync { $0.received.first?.data == message }, "the entire message arrived intact")
    }

    @Test func aDataWriteCutOffBeforeTheEndIsNotSent() async throws {
        let h = try Harness { _, smtp in smtp.stallInData = true }
        let client = try await SMTPClient.connect(h.settings.smtp, password: Secret(testPassword), timeout: 1, trust: .test)
        let body = Data(String(repeating: String(repeating: "y", count: 76) + "\r\n", count: 32_000_000 / 78).utf8)
        await #expect {
            try await client.send(from: "alex@mail.example.com", recipients: ["jo@example.org"], message: Data("Subject: big\r\n\r\n".utf8) + body)
        } throws: { error in
            if case .notSent = error as? SendFailure { return true }
            return false
        }
        #expect(h.smtpSync { $0.received.isEmpty })
    }

    // MARK: N6

    @Test func searchLooksOnlyThroughTheNewestMessages() async throws {
        let h = try Harness()
        let provider = IMAPProvider(settings: h.settings, passwords: h.passwords, trust: .test, timeout: 5, files: h.files, searchWindow: 3)
        // Only the first message says this, and it is older than the newest three.
        #expect(try await provider.search("Can you do the site walk", limit: 10).isEmpty)
        #expect(h.imapSync { $0.searches }.contains { $0.hasPrefix("4:6 TEXT") })
        #expect(try await provider.search("\"Or Thursday\"", limit: 10).map(\.subject) == ["Re: Lunch"])
    }

    // MARK: Unsolicited answers in a thread lookup

    @Test func aThreadLookupIgnoresFetchAnswersItDidNotAskFor() async throws {
        let h = try Harness { imap, _ in
            let inbox = imap.mailbox("INBOX")!
            // An old "Re: Lunch" from Jo with no References, outside the window the inbox reads.
            inbox.messages.insert(.mail(uid: 200, from: "Jo Park <jo@example.org>", subject: "Re: Lunch", id: "<old@example.org>",
                                        date: "Mon, 2 Nov 2026 12:00:00 +1100", part: .text("Old note.")), at: 0)
            for n in 0..<57 {
                inbox.messages.append(.mail(uid: 300 + n, from: "Shop <shop@tiles.example.com>", subject: "Order \(n)", id: "<f\(n)@tiles.example.com>",
                                            date: "Mon, 5 Oct 2026 10:00:00 +1100", part: .text("Shipped.")))
            }
            inbox.uidNext = 400
            // The server volunteers that old message in every FETCH answer.
            imap.unsolicitedUID = 200
        }
        let provider = h.provider()
        let thread = try #require(lunch(try await provider.fetchInbox(limit: 21)))
        #expect(thread.messages.map(\.id) == ["<b1@example.org>", "<b2@example.org>"])
        let opened = try await provider.fetchThread(id: thread.id)
        #expect(opened.messages.map(\.id) == ["<b1@example.org>", "<b2@example.org>"])
    }
}
#endif
