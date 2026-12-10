// Tests for parsing gog's thread JSON into models: messages, addresses, isFromMe, unread, bulk and the web URL.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

struct ParsingTests {
    let base = 1_795_000_000_000

    func build(_ messages: [[String: Any]], id: String = "t1") throws -> MailThread {
        let thread = try GmailParsing.decodeThread(Fixture.thread(id: id, messages: messages))
        return try GmailParsing.build(thread: thread, fallbackID: id, account: testAccount)
    }

    @Test func parsesMessagesOldestFirstWithPlainBodyPreferred() throws {
        let newer = Fixture.message(id: "m2", thread: "t1", from: "Owner <owner@example.test>", ms: base + 60_000, labels: ["SENT"], plain: "Works for me.")
        let older = Fixture.message(id: "m1", thread: "t1", from: "\"Sam, Example\" <sam@example.test>", to: "Owner <owner@example.test>, Pat <pat@example.test>",
                                    ms: base, labels: ["INBOX", "UNREAD", "CATEGORY_PERSONAL"], plain: "Lunch Friday?", html: "<p>HTML version</p>")
        let thread = try build([newer, older])
        #expect(thread.messages.map(\.id) == ["m1", "m2"])
        #expect(thread.messages[0].bodyText == "Lunch Friday?")
        #expect(thread.messages[0].from == MailAddress(name: "Sam, Example", email: "sam@example.test"))
        #expect(thread.messages[0].to.map(\.email) == ["owner@example.test", "pat@example.test"])
        #expect(thread.messages[0].snippet == "A & B snippet")
        #expect(thread.messages[0].date == Date(timeIntervalSince1970: Double(base) / 1000))
        #expect(thread.subject == "Lunch plans")
        #expect(thread.accountID == "owner@example.test")
        #expect(thread.isUnread)
        #expect(!thread.isBulk)
    }

    @Test func anUnsentDraftIsNotAlexsReply() throws {
        let ask = Fixture.message(id: "m1", thread: "t1", from: "Nadia <nadia@example.test>", ms: base, labels: ["INBOX", "UNREAD"], plain: "Posts by Friday?")
        let draft = Fixture.message(id: "d1", thread: "t1", from: "Owner <owner@example.test>", ms: base + 60_000, labels: ["DRAFT"], plain: "Sure, I'll")
        let thread = try build([ask, draft])
        #expect(thread.messages.map(\.id) == ["m1"])
        #expect(!thread.isReplied, "an unsent draft does not make the thread replied")
        #expect(thread.lastIncoming?.id == "m1")
        #expect(throws: MailError.self) { try build([draft]) }
    }

    @Test func htmlOnlyMessageIsStripped() throws {
        let m = Fixture.message(id: "m1", thread: "t1", from: "sam@example.test", ms: base, html: "<div>Hi <b>there</b></div>")
        #expect(try build([m]).messages[0].bodyText == "Hi there")
    }

    @Test func isFromMeByAddressCaseInsensitiveOrSentLabel() throws {
        let byAddress = Fixture.message(id: "a", thread: "t1", from: "OWNER@example.TEST", ms: base, plain: "x")
        let bySent = Fixture.message(id: "b", thread: "t1", from: "alias@example.test", ms: base + 1, labels: ["SENT"], plain: "y")
        let other = Fixture.message(id: "c", thread: "t1", from: "sam@example.test", ms: base + 2, plain: "z")
        let thread = try build([byAddress, bySent, other])
        #expect(thread.messages.map(\.isFromMe) == [true, true, false])
        #expect(thread.lastIncoming?.id == "c")
    }

    @Test func unreadComesFromLabel() throws {
        let read = Fixture.message(id: "a", thread: "t1", from: "sam@example.test", ms: base, labels: ["INBOX"], plain: "x")
        #expect(try build([read]).isUnread == false)
    }

    @Test func bulkByCategoryLabels() throws {
        for label in ["CATEGORY_PROMOTIONS", "CATEGORY_UPDATES", "CATEGORY_FORUMS", "CATEGORY_SOCIAL"] {
            let m = Fixture.message(id: "a", thread: "t1", from: "shop@example.test", ms: base, labels: ["INBOX", label], plain: "sale")
            #expect(try build([m]).isBulk, "\(label)")
        }
        let personal = Fixture.message(id: "a", thread: "t1", from: "sam@example.test", ms: base, labels: ["INBOX", "CATEGORY_PERSONAL"], plain: "hi")
        #expect(try build([personal]).isBulk == false)
    }

    @Test func importantUpdatesIsKeptLikeTheTriageCollector() throws {
        let m = Fixture.message(id: "a", thread: "t1", from: "office@example.test", ms: base, labels: ["INBOX", "CATEGORY_UPDATES", "IMPORTANT"], plain: "Your enrolment")
        #expect(try build([m]).isBulk == false)
    }

    @Test func bulkByNoReplySenders() throws {
        for sender in ["no-reply@example.test", "noreply@example.test", "Shop <do-not-reply@example.test>", "mailer-daemon@example.test", "bounce+123@example.test", "no_reply@example.test"] {
            let m = Fixture.message(id: "a", thread: "t1", from: sender, ms: base, plain: "x")
            #expect(try build([m]).isBulk, "\(sender)")
        }
        let m = Fixture.message(id: "a", thread: "t1", from: "reply.team@example.test", ms: base, plain: "x")
        #expect(try build([m]).isBulk == false)
    }

    @Test func bulkByListUnsubscribeHeader() throws {
        let m = Fixture.message(id: "a", thread: "t1", from: "news@example.test", ms: base, plain: "x",
                                extraHeaders: [Fixture.header("List-Unsubscribe", "<mailto:u@example.test>")])
        #expect(try build([m]).isBulk)
    }

    @Test func listUnsubscribeHeaderValuesAreKept() throws {
        let m = Fixture.message(id: "a", thread: "t1", from: "news@example.test", ms: base, plain: "x",
                                extraHeaders: [Fixture.header("List-Unsubscribe", "<https://example.com/u>"),
                                               Fixture.header("List-Unsubscribe-Post", "List-Unsubscribe=One-Click")])
        let message = try build([m]).messages[0]
        #expect(message.listUnsubscribe == "<https://example.com/u>")
        #expect(message.listUnsubscribePost == "List-Unsubscribe=One-Click")
    }

    /// Gmail keeps an important update out of the fold, so its headers are what say no person reads a reply to it.
    @Test func automatedHeadersMarkTheMessage() throws {
        let alert = Fixture.message(id: "a", thread: "t1", from: "security@example.test", ms: base, labels: ["INBOX", "CATEGORY_UPDATES", "IMPORTANT"],
                                    plain: "New sign-in", extraHeaders: [Fixture.header("Auto-Submitted", "auto-generated")])
        let thread = try build([alert])
        #expect(!thread.isBulk && thread.messages[0].isAutomated)
        #expect(!AutomatedMail.takesReply(thread))
        let person = Fixture.message(id: "a", thread: "t1", from: "sam@example.test", ms: base, plain: "Lunch?",
                                     extraHeaders: [Fixture.header("Auto-Submitted", "no")])
        #expect(try build([person]).messages[0].isAutomated == false)
    }

    @Test func threadIEverWroteInIsNotBulk() throws {
        let theirs = Fixture.message(id: "a", thread: "t1", from: "news@example.test", ms: base, labels: ["INBOX", "CATEGORY_PROMOTIONS"], plain: "x")
        let mine = Fixture.message(id: "b", thread: "t1", from: "owner@example.test", ms: base + 1, labels: ["SENT"], plain: "Please unsubscribe me")
        #expect(try build([theirs, mine]).isBulk == false)
    }

    @Test func webURLUsesAuthuserAndThreadID() throws {
        let m = Fixture.message(id: "a", thread: "t9", from: "sam@example.test", ms: base, plain: "x")
        let thread = try build([m], id: "t9")
        #expect(thread.webURL?.absoluteString == "https://mail.google.com/mail/u/?authuser=Owner@Example.test#inbox/t9")
    }

    @Test func encodedWordSubjectsAndNamesDecode() throws {
        let m = Fixture.message(id: "a", thread: "t1", from: "=?UTF-8?B?Q2Fmw6k=?= <cafe@example.test>", subject: "=?UTF-8?Q?Caf=C3=A9_menu?=", ms: base, plain: "x")
        let thread = try build([m])
        #expect(thread.subject == "Café menu")
        #expect(thread.messages[0].from.name == "Café")
    }

    @Test func emptyThreadAndGarbageThrow() {
        #expect(throws: MailError.self) { try GmailParsing.build(thread: GmailAPIThread(id: "x", messages: []), fallbackID: "x", account: testAccount) }
        #expect(throws: MailError.self) { try GmailParsing.decodeThread("not json") }
    }
}
