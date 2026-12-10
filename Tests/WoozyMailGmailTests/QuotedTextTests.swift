// Tests that the quoted earlier mail a cleaner cuts is kept for Show quoted text without changing what is shown, and that a designed page offers the control only when it hid a quote.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

struct QuotedTextTests {
    private let plainReply = "Sounds good, see you Friday.\n\nOn Thu, 26 Nov 2026 at 09:00, Sam Example <sam@example.test> wrote:\n> Are you free Friday?\n> Let me know."

    @Test func aPlainReplyKeepsItsCutQuote() {
        #expect(GmailBodyCleaner.clean(plainReply, isHTML: false) == "Sounds good, see you Friday.")
        let quoted = GmailBodyCleaner.quoted(plainReply, isHTML: false)
        #expect(quoted?.contains("Are you free Friday?") == true)
        #expect(quoted?.contains("Let me know.") == true)
        #expect(quoted?.contains("\n> ") == false, "the quote marks are gone")
    }

    @Test func aGmailQuoteDivIsKept() {
        let html = #"<div>Thanks, yes.</div><div class="gmail_quote"><div>On Thu Sam wrote:</div><blockquote class="gmail_quote">Are you free Friday?</blockquote></div>"#
        #expect(GmailBodyCleaner.clean(html, isHTML: true) == "Thanks, yes.")
        let quoted = GmailBodyCleaner.quoted(html, isHTML: true)
        #expect(quoted?.contains("Are you free Friday?") == true)
    }

    @Test func nothingCutMeansNoQuote() {
        #expect(GmailBodyCleaner.quoted("Just a note.", isHTML: false) == nil)
        #expect(GmailBodyCleaner.quoted("<p>Just a note.</p>", isHTML: true) == nil)
    }

    @Test func aForwardIsTheMessageNotAQuote() {
        let forward = "FYI\n\n---------- Forwarded message ---------\nFrom: Sam <sam@example.test>\nSubject: Plans\n\nSee you Friday."
        #expect(GmailBodyCleaner.quoted(forward, isHTML: false) == nil)
    }

    @Test func theKeptQuoteIsCapped() {
        let long = "Ok.\n\nOn Thu, Sam <sam@example.test> wrote:\n" + String(repeating: "> a long old line of the earlier mail\n", count: 600)
        #expect((GmailBodyCleaner.quoted(long, isHTML: false)?.count ?? 0) <= BodyText.quoteLimit + 1)
    }

    @Test func aMessageWithoutTheFieldStillDecodes() throws {
        let message = MailMessage(id: "m", threadID: "t", from: MailAddress(email: "a@example.com"), subject: "s", date: Date(timeIntervalSince1970: 0), bodyText: "x", quotedText: "old")
        let data = try JSONEncoder().encode(message)
        #expect(try JSONDecoder().decode(MailMessage.self, from: data).quotedText == "old")
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "quotedText")
        let old = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(MailMessage.self, from: old).quotedText == nil)
    }

    @Test func aPageOffersShowQuotedTextOnlyWhenItHidAQuote() {
        let withQuote = BodyHTML.document(for: #"<p>Yes.</p><div class="gmail_quote">older mail</div>"#)
        #expect(BodyHTML.hidesQuotes(in: withQuote))
        #expect(withQuote.contains("html:not(.wm-quotes) :is(.gmail_quote"))
        #expect(!BodyHTML.hidesQuotes(in: BodyHTML.document(for: "<p>Yes.</p>")))
        let forward = BodyHTML.document(for: #"<p>Forwarded message</p><div class="gmail_quote">kept</div>"#)
        #expect(!BodyHTML.hidesQuotes(in: forward), "a forward shows its quote, so nothing is hidden")
        let cite = BodyHTML.document(for: #"<p>Yes.</p><blockquote type="cite">older</blockquote>"#)
        #expect(BodyHTML.hidesQuotes(in: cite))
    }

    @Test func theHiddenByDefaultRuleIsUnchangedInEffect() {
        let page = BodyHTML.document(for: #"<div class="gmail_quote">x</div>"#)
        #expect(page.contains("{ display: none !important; }"))
        #expect(page.contains("Content-Security-Policy"))
        #expect(!page.contains("<script"))
    }
}
