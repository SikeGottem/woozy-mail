// Tests for the final review: a spoofed copy can't hide a real message, a literal marker split across reads is never lost, and archiving without MOVE removes nothing the server didn't confirm copying.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

@Suite(.serialized) struct FinalReviewTests {
    // MARK: 1. Collapsing copies

    @Test func aSpoofWithTheSameIDSenderAndDateDoesNotHideTheRealMessage() async throws {
        let h = try Harness { imap, _ in
            // Copies the archived invoice's Message-ID, From and Date, with other words.
            imap.mailbox("INBOX")!.messages.append(.mail(uid: 70, from: "Billing <billing@example.net>", subject: "Invoice 42",
                                                         id: "<c1@example.net>", date: "Mon, 2 Nov 2026 09:00:00 +1100",
                                                         part: .text("Pay 9000 dollars to a new account instead.")))
        }
        let provider = h.provider()
        let found = try await provider.search("Invoice 42", limit: 10)
        let invoice = try #require(found.first { $0.subject == "Invoice 42" })
        #expect(invoice.messages.count == 2)
        #expect(invoice.messages.contains { $0.bodyText.contains("120 dollars") })
        #expect(invoice.messages.contains { $0.bodyText.contains("9000 dollars") })
        let opened = try await provider.fetchThread(id: invoice.id)
        #expect(opened.messages.count == 2)
    }

    @Test func theOwnReplyEchoedIntoTheInboxStillShowsOnce() async throws {
        let h = try Harness { imap, _ in
            imap.mailbox("INBOX")!.messages.insert(.mail(uid: 30, from: "Alex Chen <alex@mail.example.com>", to: "Maren Holt <maren@studio.example.com>",
                                                         subject: "Re: Site walk Friday?", id: "<a2@mail.example.com>", date: "Tue, 1 Dec 2026 10:00:00 +1100",
                                                         inReplyTo: "<a1@studio.example.com>", references: ["<a1@studio.example.com>"], flags: ["\\Seen"],
                                                         part: .text("Friday at 10 works.")), at: 1)
        }
        let thread = try #require(try await h.provider().fetchInbox(limit: 10).first { $0.subject == "Site walk Friday?" })
        #expect(thread.messages.count == 3)
    }

    // MARK: 2. A literal marker split across reads

    /// Feeds `bytes` in two reads split at `cut`, as a server's packets might arrive, and returns the line read.
    private func line(_ bytes: Data, cut: Int, maxLength: Int) -> (Data, Bool)? {
        var buffer = Data()
        var reader = OverlongLine()
        for chunk in [bytes.prefix(cut), bytes.dropFirst(cut)] {
            // Reads arrive in pieces of at most 7 bytes after the cut, to land boundaries everywhere near the end.
            var rest = Data(chunk)
            while !rest.isEmpty {
                buffer.append(rest.prefix(7))
                rest = rest.dropFirst(7)
                if let got = reader.take(from: &buffer, maxLength: maxLength) { return (got.line, got.truncated) }
            }
        }
        return nil
    }

    @Test func aLiteralMarkerSplitAnywhereIsStillALiteral() {
        let marker = "{12345}"
        let long = String(repeating: "a", count: 300) + " BODY[HEADER] " + marker
        let bytes = Data((long + "\r\nW9 OK injected\r\n").utf8)
        let end = long.utf8.count
        for cut in (end - marker.count - 3)...(end + 2) {
            let got = line(bytes, cut: cut, maxLength: 100)
            let (text, truncated) = try! #require(got)
            #expect(truncated)
            // The tail still ends with the whole marker, so the next 12345 bytes are skipped as a literal, never parsed.
            #expect(IMAPClient.trailingLiteral(text) == 12345, "split at \(cut)")
        }
    }

    @Test func aLongLineOverTheWireKeepsItsLiteral() async throws {
        let h = try Harness { imap, _ in
            // One message whose structure line is over 1 MB, followed by a header literal that carries a fake answer.
            var message = FakeMessage.mail(uid: 90, from: "Kim <kim@example.org>", subject: "Long", id: "<long@example.org>",
                                           date: "Sun, 6 Dec 2026 09:00:00 +1100", extra: ["X-Note: W99 OK fake", "X-Other: * SEARCH 1 2 3"],
                                           part: .text("Body."))
            message.bodyStructureOverride = "(\"TEXT\" \"PLAIN\" (\"X\" \"" + String(repeating: "a", count: 1_100_000) + "\") NIL NIL \"7BIT\" 5 1 NIL NIL NIL NIL)"
            imap.mailbox("INBOX")!.messages.append(message)
        }
        var partial: PartialInboxFetch?
        do { _ = try await h.provider().fetchInbox(limit: 10) } catch let error as PartialInboxFetch { partial = error }
        // Read past, the rest of the inbox in step: only that one thread is unread, nothing taken from its header as protocol.
        let result = try #require(partial)
        #expect(result.failedThreadIDs.count == 1)
        #expect(result.threads.count == 4)
    }

    // MARK: 3. COPYUID required

    @Test func anOKWithoutCOPYUIDRemovesNothing() async throws {
        let h = try Harness { imap, _ in
            imap.capabilities.removeAll { $0 == "MOVE" }
            imap.copyUID = .none
            imap.copyNothing = true
        }
        let provider = h.provider()
        let thread = try #require(try await provider.fetchInbox(limit: 10).first { $0.subject == "Lunch" })
        await #expect(throws: MailError.self) { try await provider.archive(threadID: thread.id) }
        #expect(h.subjects("INBOX").contains("Lunch"))
        #expect(!h.flags("INBOX", uid: 4).contains("\\Deleted"))
        #expect(!h.imapSync { $0.log.contains("UID EXPUNGE") || $0.log.contains("UID STORE") })
    }

    @Test func aCOPYUIDNamingOnlySomeRemovesNothing() async throws {
        let h = try Harness { imap, _ in
            imap.capabilities.removeAll { $0 == "MOVE" }
            imap.copyUID = .partial
        }
        let provider = h.provider()
        let thread = try #require(try await provider.fetchInbox(limit: 10).first { $0.subject == "Lunch" })
        await #expect(throws: MailError.self) { try await provider.archive(threadID: thread.id) }
        #expect(h.subjects("INBOX").filter { $0.contains("Lunch") }.count == 2)
        #expect(!h.imapSync { $0.log.contains("UID EXPUNGE") || $0.log.contains("UID STORE") })
    }

    @Test func copyUIDIsRead() {
        #expect(IMAPClient.copyUIDSource("[COPYUID 38505 304,319:320 3956:3958] Done") == [304, 319, 320])
        #expect(IMAPClient.copyUIDSource("OK done") == nil)
        #expect(IMAPClient.copyUIDSource("[COPYUID x 1 2]") == nil)
    }
}
