// Tests for turning raw message bodies into clean plain text.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

struct CleanerTests {
    @Test func plainTextDropsQuotedReply() {
        let raw = "Sounds good, see you Friday.\n\nOn Thu, 26 Nov 2026 at 09:00, Sam Example <sam@example.test> wrote:\n> Are you free Friday?\n> Let me know."
        #expect(GmailBodyCleaner.clean(raw, isHTML: false) == "Sounds good, see you Friday.")
    }

    @Test func dropsQuoteLinesAndOriginalMessageMarker() {
        let raw = "Thanks!\n> older line\nMore text\n-----Original Message-----\nFrom: Sam\nSent: Monday\nold stuff"
        #expect(GmailBodyCleaner.clean(raw, isHTML: false) == "Thanks!\nMore text")
    }

    @Test func htmlBecomesTextWithoutScriptsPixelsOrBlockquotes() {
        let html = """
        <html><head><style>p{color:red}</style><title>t</title></head><body>
        <p>Hello&nbsp;there &amp; welcome</p><img src="https://track.example.test/p.gif" width="1" height="1">
        <script>alert(1)</script><div>Second<br>line</div>
        <blockquote>old quoted reply</blockquote>
        </body></html>
        """
        let out = GmailBodyCleaner.clean(html, isHTML: true)
        #expect(out.contains("Hello there & welcome"))
        #expect(out.contains("Second\nline"))
        #expect(!out.contains("alert"))
        #expect(!out.contains("track.example"))
        #expect(!out.contains("old quoted"))
        #expect(!out.contains("color:red"))
    }

    @Test func gmailQuoteDivIsCutButForwardIsKept() {
        let reply = "<div>Yes please.</div><div class=\"gmail_quote\"><div>On Mon Sam wrote:</div><blockquote>Can you?</blockquote></div>"
        #expect(GmailBodyCleaner.clean(reply, isHTML: true) == "Yes please.")
        let fwd = "<div>FYI</div><div class=\"gmail_quote\">---------- Forwarded message ---------<br>From: Pat &lt;pat@example.test&gt;<br>Subject: Venue<br><br>The venue is booked.</div>"
        let out = GmailBodyCleaner.clean(fwd, isHTML: true)
        #expect(out.contains("The venue is booked."))
        #expect(out.contains("FYI"))
    }

    @Test func forwardKeepsBodyAndDropsDateToHeaders() {
        let raw = "FYI below\n\n---------- Forwarded message ---------\nFrom: Pat <pat@example.test>\nDate: Mon, 1 Dec 2026\nSubject: Venue\nTo: Sam <sam@example.test>\n\nThe venue is booked."
        let out = GmailBodyCleaner.clean(raw, isHTML: false)
        #expect(out.contains("The venue is booked."))
        #expect(out.contains("Subject: Venue"))
        #expect(!out.contains("Date: Mon"))
        #expect(!out.contains("To: Sam"))
    }

    @Test func longURLsStayClickableButReadAsTheirSite() {
        let long = "https://track.example.test/click?u=" + String(repeating: "a1b2c3", count: 20)
        let raw = "Open https://example.test/short now\n\(long)\nSee <\(long)> too"
        let out = GmailBodyCleaner.clean(raw, isHTML: false)
        // The address is kept so the link works; what is read, and what Claude gets, is the site name.
        #expect(out.contains(long))
        let read = BodyText.plain(out)
        #expect(!read.contains("a1b2c3"))
        #expect(read.contains("track.example.test"))
        #expect(BodyText.pieces(out).contains(.link(label: "track.example.test", url: URL(string: long)!)))
    }

    @Test func capsLengthAndMarksTheCut() {
        let raw = String(repeating: "word ", count: 5000)
        let out = GmailBodyCleaner.clean(raw, isHTML: false)
        #expect(out.count <= BodyText.limit + 3)
        #expect(BodyText.wasCut(out))
        #expect(!BodyText.wasCut(GmailBodyCleaner.clean("short", isHTML: false)))
    }

    @Test func htmlLinksKeepTheirWordsAndTarget() {
        let html = #"<p>Your order shipped. <a href="https://shop.example.test/track?id=1&amp;x=2" style="c">Track <b>it</b></a> or <a href="https://shop.example.test/a"><img src="x.png"></a>email <a href="mailto:help@example.test">help@example.test</a>.</p>"#
        let out = GmailBodyCleaner.clean(html, isHTML: true)
        #expect(out == "Your order shipped. [Track it](https://shop.example.test/track?id=1&x=2) or email help@example.test.")
        #expect(BodyText.plain(out) == "Your order shipped. Track it or email help@example.test.")
    }

    @Test func hardWrappedPlainTextIsRejoinedIntoParagraphs() {
        let raw = """
        Hi Alex, thanks for sending the first round of concepts through so quickly, the
        team had a look this morning and we are really happy with the direction you took
        on the second option, which felt the most like us and the easiest to roll out.
        Could you send a revised version by Friday?

        A few notes:
        - make the logo a touch larger on the signage, it gets lost from the road outside
        - keep the green

        Thanks,
        Maren
        """
        let out = GmailBodyCleaner.clean(raw, isHTML: false)
        let paragraphs = out.components(separatedBy: "\n\n")
        #expect(paragraphs[0].hasPrefix("Hi Alex, thanks for sending"))
        #expect(paragraphs[0].hasSuffix("Could you send a revised version by Friday?"))
        #expect(!paragraphs[0].contains("\n"))
        // Lists, sign-offs and short lines keep their own lines.
        #expect(paragraphs[1] == "A few notes:\n- make the logo a touch larger on the signage, it gets lost from the road outside\n- keep the green")
        #expect(paragraphs[2] == "Thanks,\nMaren")
    }

    @Test func spacedOutLinkInBracketsReadsAsItsSite() {
        let out = GmailBodyCleaner.clean("New season ( https://shop.example.test/new?utm=1 ) Shop", isHTML: false)
        #expect(BodyText.plain(out) == "New season (shop.example.test) Shop")
    }

    @Test func invisiblePaddingAndRuleLinesBecomeOneBlankLine() {
        let pad = String(repeating: "\u{2007}\u{200C}\u{00A0}\u{034F} ", count: 20)
        let raw = "Sale ends tonight.\n\(pad)\n\(pad)\n\(pad)\n=========\n→\nShop now"
        #expect(GmailBodyCleaner.clean(raw, isHTML: false) == "Sale ends tonight.\n\nShop now")
    }

    @Test func entitiesDecode() {
        #expect(GmailBodyCleaner.decodeEntities("a &amp; b &#39;c&#x27; &lt;d&gt;") == "a & b 'c' <d>")
    }
}

struct DesignedEmailTests {
    @Test func typedNotesAreNotDesignedButNewslettersAre() {
        #expect(!BodyHTML.isDesigned(#"<div dir="ltr">Hi Alex,<br>Friday works.<div><img src="https://x.example/sig.png"></div></div>"#))
        #expect(!BodyHTML.isDesigned("<table><tr><td>one signature table</td></tr></table><img src='a.png'>"))
        let newsletter = String(repeating: "<table bgcolor='#fff'><tr><td><img src='https://x.example/a.png'></td></tr></table>", count: 3)
        #expect(BodyHTML.isDesigned(newsletter))
    }

    @Test func pageStripsEverythingActiveAndTrackingPixels() {
        let html = """
        <html><head><base href="https://evil.example/"><link rel="stylesheet" href="https://evil.example/a.css">
        <meta http-equiv="refresh" content="0;url=https://evil.example"></head>
        <body onload="steal()"><script>steal()</script><iframe src="https://evil.example"></iframe>
        <form action="https://evil.example"><input name="password"></form>
        <p onclick='steal()'>Your order shipped.</p>
        <img src="https://shop.example/banner.png" width="560" height="200">
        <img src="https://track.example/open.gif" width="1" height="1">
        <img src="https://track.example/o2.gif" style="display:none">
        </body></html>
        """
        let page = BodyHTML.document(for: html)
        for gone in ["<script", "steal()", "<iframe", "<form", "<base", "<link", "refresh", "track.example", "onload", "onclick"] {
            #expect(!page.contains(gone), "still has \(gone)")
        }
        #expect(page.contains("Your order shipped."))
        #expect(page.contains("https://shop.example/banner.png"))
        // The page forbids again what was stripped: nothing loads but https images and inline styles.
        #expect(page.contains("default-src 'none'"))
        #expect(page.contains("img-src https: data:"))
        #expect(page.contains("form-action 'none'"))
    }

    @Test func quotedRepliesAreHiddenButForwardsAreNot() {
        #expect(BodyHTML.document(for: "<div>ok</div><div class='gmail_quote'>earlier</div>").contains(".gmail_quote, .gmail_extra"))
        #expect(!BodyHTML.document(for: "<div class='gmail_quote'>---------- Forwarded message ---------</div>").contains(".gmail_quote, .gmail_extra"))
    }
}
