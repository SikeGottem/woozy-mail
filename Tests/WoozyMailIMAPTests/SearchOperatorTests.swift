// Checks IMAP search with Gmail-style operators: the SEARCH keys and mailboxes built from a parsed search, and searches run end to end against the fake server.
#if canImport(Network) && canImport(Security)
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

struct SearchKeyTests {
    private let now = Harness.sendDate

    @Test func everyOperatorBecomesItsKey() {
        let query = MailQuery(#"from:maren to:alex subject:"site walk" friday "at 10" -tiles is:unread is:starred after:2026-12-01 before:2026-12-05"#)
        #expect(IMAPSearch.render(IMAPSearch.keys(query, now: now))
                == #"FROM "maren" OR TO "alex" CC "alex" SUBJECT "site walk" TEXT "friday" TEXT "at 10" NOT TEXT "tiles" UNSEEN FLAGGED SINCE 1-Dec-2026 BEFORE 5-Dec-2026"#)
    }

    @Test func plainWordsAreEachLookedForAndAPhraseStaysWhole() {
        #expect(IMAPSearch.render(IMAPSearch.keys(MailQuery("site walk"), now: now)) == #"TEXT "site" TEXT "walk""#)
        #expect(IMAPSearch.render(IMAPSearch.keys(MailQuery("\"site walk\""), now: now)) == #"TEXT "site walk""#)
        #expect(IMAPSearch.render(IMAPSearch.keys(MailQuery("is:read"), now: now)) == "SEEN")
    }

    @Test func newerThanCountsBackFromNowAndAttachmentsHaveNoKey() {
        let since = MailQuery.Day.of(now.addingTimeInterval(-60 * 86_400)).imap
        #expect(IMAPSearch.render(IMAPSearch.keys(MailQuery("in:sent newer_than:60d"), now: now)) == "SINCE \(since)")
        #expect(IMAPSearch.render(IMAPSearch.keys(MailQuery("has:attachment"), now: now)) == "ALL")
    }

    @Test func inAndNotInPickTheMailboxes() {
        let boxes = Mailboxes(inbox: "INBOX", sent: "Sent", archive: "Archive")
        #expect(IMAPSearch.mailboxes(MailQuery("x"), boxes) == ["INBOX", "Archive", "Sent"])
        #expect(IMAPSearch.mailboxes(MailQuery("in:sent x"), boxes) == ["Sent"])
        #expect(IMAPSearch.mailboxes(MailQuery("-in:inbox -in:sent -in:drafts -in:spam -in:trash"), boxes) == ["Archive"])
        #expect(IMAPSearch.mailboxes(MailQuery("in:drafts x"), boxes).isEmpty)
        #expect(IMAPSearch.mailboxes(MailQuery("in:inbox in:sent x"), boxes).isEmpty)
        #expect(IMAPSearch.mailboxes(MailQuery("x"), Mailboxes(inbox: "INBOX")) == ["INBOX"])
    }

    @Test func onlyWhatIMAPCanAnswerIsAsked() {
        #expect(IMAPSearch.canAnswer(MailQuery("is:starred")))
        #expect(IMAPSearch.canAnswer(MailQuery("in:sent newer_than:60d")))
        #expect(!IMAPSearch.canAnswer(MailQuery("is:important")))
        #expect(!IMAPSearch.canAnswer(MailQuery("label:work invoice")))
        #expect(!IMAPSearch.canAnswer(MailQuery("from:")))
    }

    @Test func stringsGoQuotedOrAsLiteralsAfterTheRange() throws {
        let pieces = try IMAPSearch.pieces(IMAPSearch.keys(MailQuery("from:zoë café"), now: now), prefix: "4:6") { text in
            IMAPWire.needsLiteral(text) ? [.literal(Data(text.utf8))] : [.text(try IMAPWire.quoted(text))]
        }
        let wire = pieces.map { piece -> String in
            switch piece {
            case .text(let text): text
            case .literal(let data): "{\(data.count)}" + String(decoding: data, as: UTF8.self)
            }
        }.joined()
        #expect(wire == "4:6 FROM {4}zoë TEXT {5}café")
        #expect(throws: MailError.self) {
            _ = try IMAPSearch.pieces([.word("TEXT"), .value("a\r\nb")], prefix: nil) { text in [.text(try IMAPWire.quoted(text))] }
        }
    }
}

@Suite(.serialized) struct SearchOperatorProviderTests {
    @Test func fromAndWordsMeetOnTheServer() async throws {
        let h = try Harness()
        // Only Jo's second message says Thursday; found together, the two read as one conversation.
        #expect(try await h.provider().search("from:jo thursday", limit: 10).map(\.subject) == ["Re: Lunch"])
        #expect(try await h.provider().search("from:maren thursday", limit: 10).isEmpty)
        #expect(try await h.provider().search("from:jo", limit: 10).map(\.subject) == ["Lunch"])
        #expect(h.imapSync { $0.searches }.contains { $0.contains("FROM jo TEXT thursday") })
    }

    @Test func unreadDatesAndPlaces() async throws {
        let h = try Harness()
        #expect(try await h.provider().search("is:unread lunch", limit: 10).map(\.subject) == ["Re: Lunch"])
        #expect(try await h.provider().search("is:unread tiles", limit: 10).isEmpty)
        #expect(try await h.provider().search("before:2026-11-30 tiles", limit: 10).map(\.subject) == ["Invoice 42"])
        #expect(try await h.provider().search("after:2026-12-03 lunch", limit: 10).map(\.subject) == ["Lunch"])
        #expect(try await h.provider().search("after:2026-12-03 tiles", limit: 10).isEmpty)
        // Found in Sent, handed back whole.
        let sent = try await h.provider().search("in:sent works", limit: 10)
        #expect(sent.count == 1)
        #expect(sent.first?.messages.count == 3)
    }

    @Test func hasAttachmentKeepsOnlyThreadsWithFiles() async throws {
        let h = try Harness()
        #expect(try await h.provider().search("has:attachment friday", limit: 10).map(\.subject) == ["Site walk Friday?"])
        #expect(try await h.provider().search("has:attachment lunch", limit: 10).isEmpty)
    }

    @Test func aSearchIMAPCannotAnswerAsksNothing() async throws {
        let h = try Harness()
        #expect(try await h.provider().search("label:work invoice", limit: 10).isEmpty)
        #expect(try await h.provider().search("is:important", limit: 10).isEmpty)
        #expect(h.imapSync { $0.searches }.isEmpty)
    }
}
#endif
