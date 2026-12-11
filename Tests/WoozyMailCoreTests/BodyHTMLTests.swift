// Tests BodyHTML design detection, tracking-pixel stripping, web-picture detection, and DraftContext habits parity.
import Foundation
import Testing
@testable import WoozyMailCore

@Suite("BodyHTML and habits")
struct BodyHTMLTests {
    @Test func isDesignedRequiresThreeTablesAndVisualCueCaseInsensitively() {
        #expect(!BodyHTML.isDesigned("<table></table><table></table><img src='a.png'>"))
        #expect(!BodyHTML.isDesigned("<table></table><table></table><table></table><p>plain text only</p>"))
        #expect(BodyHTML.isDesigned("<TABLE></TABLE><Table></Table><table></table><IMG src='https://x.example/a.png'>"))
        #expect(BodyHTML.isDesigned("<table></table><table></table><table></table><td BGCOLOR='#fff'>hi</td>"))
        #expect(BodyHTML.isDesigned("<table></table><table></table><table></table><div style='Background:#eee'>hi</div>"))
    }

    @Test func dropTrackingPixelsRemovesTinyAndHiddenImagesInSinglePass() {
        let html = """
        <p>Hello</p>
        <img src="https://track.example/a.gif" width="1" height="1">
        <img src="https://cdn.example/hero.png" width="600" height="300">
        <IMG SRC="https://track.example/b.gif" STYLE="width:0px;height:0px;">
        <img src="https://track.example/c.gif" style="display: none;">
        <img src="https://track.example/d.gif" style="visibility:hidden">
        <img src="https://track.example/e.gif" height=2>
        <img src="https://cdn.example/logo.png" width="120" height="40">
        """
        let cleaned = BodyHTML.dropTrackingPixels(html)
        #expect(!cleaned.contains("track.example/a.gif"))
        #expect(!cleaned.contains("track.example/b.gif"))
        #expect(!cleaned.contains("track.example/c.gif"))
        #expect(!cleaned.contains("track.example/d.gif"))
        #expect(!cleaned.contains("track.example/e.gif"))
        #expect(cleaned.contains("cdn.example/hero.png"))
        #expect(cleaned.contains("cdn.example/logo.png"))
        #expect(cleaned.contains("<p>Hello</p>"))
    }

    @Test func dropTrackingPixelsReturnsUnchangedHTMLWhenNoPixelsPresent() {
        let html = #"<p>Hi</p><img src="https://cdn.example/photo.jpg" width="400" height="300">"#
        #expect(BodyHTML.dropTrackingPixels(html) == html)
    }

    @Test func hasWebPicturesWorksOnBothRawHTMLAndSanitizedDocuments() {
        let onlyPixel = #"<p>Hi</p><img src="https://track.example/p.gif" width="1" height="1">"#
        #expect(!BodyHTML.hasWebPictures(onlyPixel))
        #expect(!BodyHTML.hasWebPictures(BodyHTML.document(for: onlyPixel)))

        let realImage = #"<p>Hi</p><img src="https://cdn.example/pic.png" width="320" height="200">"#
        #expect(BodyHTML.hasWebPictures(realImage))
        let page = BodyHTML.document(for: realImage)
        #expect(BodyHTML.hasWebPictures(page))
        #expect(BodyHTML.hasWebPictures(BodyHTML.withoutWebPictures(page)))
    }

    @Test func documentStripsNoscriptUnquotedHandlersAndUnsafeUrlSchemes() {
        let hostile = """
        <noscript><img src="https://track.example/no.gif"></noscript>
        <img src="https://cdn.example/pic.png" onerror=alert(1) onclick="steal()" onmouseover='evil()'>
        <a href="javascript:alert(2)">Bad JS</a>
        <a href='vbscript:msgbox(1)'>Bad VBS</a>
        <a href="data:text/html,<script>alert(3)</script>">Bad Data</a>
        <a xlink:href=javascript:void(0)>Bad XLink</a>
        """
        let doc = BodyHTML.document(for: hostile)
        #expect(!doc.localizedCaseInsensitiveContains("<noscript"))
        #expect(!doc.localizedCaseInsensitiveContains("onerror"))
        #expect(!doc.localizedCaseInsensitiveContains("onclick"))
        #expect(!doc.localizedCaseInsensitiveContains("onmouseover"))
        #expect(!doc.localizedCaseInsensitiveContains("javascript:"))
        #expect(!doc.localizedCaseInsensitiveContains("vbscript:"))
        #expect(!doc.localizedCaseInsensitiveContains("data:text/html"))
    }

    @Test func documentStripsNestedObfuscatedTagsToFixedPoint() {
        let nested = """
        <p>Safe text</p>
        <scr<script>ipt>alert(1)</scr</script>ipt>
        <if<iframe src="https://evil.example"></iframe>rame src="https://evil.example">
        <no<noscript></noscript>script><img src="https://track.example/p.gif"></noscript>
        """
        let doc = BodyHTML.document(for: nested)
        #expect(doc.contains("Safe text"))
        #expect(!doc.localizedCaseInsensitiveContains("<script"))
        #expect(!doc.localizedCaseInsensitiveContains("<iframe"))
        #expect(!doc.localizedCaseInsensitiveContains("<noscript"))
    }

    @Test func draftContextHabitsFindsNewestMatchingGreetingAndSignOff() {
        let earlier = MailMessage(
            id: "m1", threadID: "t1",
            from: MailAddress(email: "alex@example.com"),
            to: [MailAddress(email: "Maren@Fernhill.Example")],
            subject: "Old",
            date: Date(timeIntervalSince1970: 100),
            bodyText: "Dear Maren,\n\nOld note.\n\nKind regards,\nAlex",
            isFromMe: true
        )
        let newer = MailMessage(
            id: "m2", threadID: "t2",
            from: MailAddress(email: "alex@example.com"),
            to: [MailAddress(email: "maren@fernhill.example")],
            subject: "New",
            date: Date(timeIntervalSince1970: 200),
            bodyText: "hey Maren,\r\n\r\nSounds good.\r\n\r\nCheers,\r\nAlex C\r\n\r\nOn Tue, Maren wrote:\r\n> Hi Alex,",
            isFromMe: true
        )
        let other = MailMessage(
            id: "m3", threadID: "t3",
            from: MailAddress(email: "alex@example.com"),
            to: [MailAddress(email: "someone-else@example.com")],
            subject: "Other",
            date: Date(timeIntervalSince1970: 300),
            bodyText: "Hello Sam,\n\nBest,\nAlex",
            isFromMe: true
        )
        let threads = [
            MailThread(id: "t1", accountID: "a", subject: "Old", messages: [earlier]),
            MailThread(id: "t2", accountID: "a", subject: "New", messages: [newer]),
            MailThread(id: "t3", accountID: "a", subject: "Other", messages: [other]),
        ]

        let habits = DraftContext.habits(with: "MAREN@fernhill.example", in: threads)
        #expect(habits.greeting == "Hey")
        #expect(habits.signOff == "Cheers,\nAlex C")
    }
}
