// Tests the tracking-pixel stripper: what it removes (tiny, hidden and known-host pictures), what it keeps (real pictures, local spacers), the counts and note, and that a designed email's page loses trackers even while pictures load.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore
import WoozyMailService

@Suite struct TrackerStripping {
    private func count(_ html: String) -> Int { Trackers.strip(html).count }

    @Test func onePixelPicturesGo() {
        #expect(count(#"<img src="https://mail.example.com/o.gif" width="1" height="1">"#) == 1)
        #expect(count(#"<img src="https://mail.example.com/o.gif" width='0' height='0' />"#) == 1)
        #expect(count(#"<img src="https://mail.example.com/o.gif" width=1 height=1>"#) == 1)
        #expect(count(#"<IMG SRC="HTTPS://mail.example.com/o.gif" WIDTH="1px" HEIGHT="1px">"#) == 1)
        #expect(count(#"<img src="//mail.example.com/o.gif" width="1" height="1">"#) == 1, "protocol-relative is still the web")
        #expect(count(#"<img src="http://mail.example.com/o.gif" style="width:1px;height:1px">"#) == 1)
        #expect(count(#"<img src="https://mail.example.com/o.gif" style="width:0;height:0">"#) == 1)
        #expect(count(#"<img src="https://mail.example.com/o.gif" width="1">"#) == 1, "one side of one pixel and no other size")
        #expect(count(#"<img src="https://mail.example.com/o.gif" width="0" height="40">"#) == 1, "zero in either direction shows nothing")
        #expect(count(#"<img src="https://mail.example.com/o.gif" width="300" style="width:1px !important;height:1px">"#) == 1, "the style wins")
    }

    @Test func hiddenPicturesGo() {
        #expect(count(#"<img src="https://mail.example.com/a.png" style="display:none">"#) == 1)
        #expect(count(#"<img src="https://mail.example.com/a.png" width="200" style="color:red; display : none !important">"#) == 1)
        #expect(count(#"<img src="https://mail.example.com/a.png" style="visibility:hidden">"#) == 1)
        #expect(count(#"<img src="https://mail.example.com/a.png" style="opacity:0">"#) == 1)
    }

    @Test func knownTrackerHostsGoEvenAtFullSize() {
        #expect(count(#"<img src="https://u99.ct.sendgrid.net/wf/open?upn=abc" width="40" height="30">"#) == 1)
        #expect(count(#"<img src="https://news.example.us1.list-manage.com/track/open.php?u=1&id=2">"#) == 1)
        #expect(count(#"<img src="https://track.hubspot.com/__ptq.gif?a=1">"#) == 1)
        #expect(count(#"<img src="https://r.us-east-1.awstrack.me/I0/abc/def">"#) == 1)
        #expect(count(#"<img src="https://www.facebook.com/tr?id=1&ev=PageView">"#) == 1)
        #expect(count(#"<img src="https://mail.example.org/track/open?id=7">"#) == 1, "a tracking path on any host")
        #expect(count(#"<img src="https://mail.example.org/open.gif">"#) == 1)
    }

    @Test func realPicturesStay() {
        let keep = [
            #"<img src="https://cdn.example.com/hero.png" width="560" height="200">"#,
            #"<img src="https://cdn.example.com/logo.png" alt="Logo">"#,
            #"<img src="https://cdn.example.com/rule.png" width="1" height="40">"#,
            #"<img src="https://cdn.example.com/rule.png" style="width:1px;height:40px">"#,
            #"<img src="https://cdn.example.com/photo.jpg" width="100%" height="auto">"#,
            #"<img src="https://cdn.example.com/photo.jpg" width="12" height="10">"#,
            #"<img src="https://www.facebook.com/trophy.png" width="30" height="30">"#,
            #"<img src="https://list-manage.com/images/banner.png" width="500">"#,
            #"<img src="https://mail.example.org/open-source.png">"#,
            #"<img data-src="https://x.example.com/a.gif" src="https://cdn.example.com/a.png" width="50" height="50">"#,
        ]
        for tag in keep {
            let result = Trackers.strip(tag)
            #expect(result.count == 0 && result.html == tag, "kept: \(tag)")
        }
    }

    /// Decision: a spacer with nothing to fetch (inline data, cid or a relative path) is harmless, so it stays and is not counted.
    /// Only a one-pixel picture that comes from the web is a tracker.
    @Test func spacersWithNoWebAddressStay() {
        let spacers = [
            #"<img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" width="1" height="1">"#,
            #"<img src="cid:spacer@example.com" width="1" height="1">"#,
            #"<img src="spacer.gif" width="1" height="1">"#,
            #"<img width="1" height="1">"#,
            #"<img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" style="display:none">"#,
        ]
        for tag in spacers { #expect(Trackers.strip(tag) == Trackers.Result(html: tag, count: 0), "kept: \(tag)") }
    }

    @Test func aSpacerTableKeepsItsLayoutAndLosesOnlyTheRemotePixel() {
        let html = #"""
        <table><tr><td><img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" width="1" height="1"></td>
        <td><img src="https://cdn.example.com/hero.png" width="500" height="120"></td></tr>
        <tr><td><img src="https://mail.example.com/s.gif" width="1" height="1"></td></tr></table>
        """#
        let result = Trackers.strip(html)
        #expect(result.count == 1)
        #expect(result.html.contains("R0lGODlhAQABAAAAACw="))
        #expect(result.html.contains("hero.png"))
        #expect(!result.html.contains("mail.example.com/s.gif"))
        #expect(result.html.contains("<table>") && result.html.contains("</table>"))
    }

    @Test func countsEveryOneAndLeavesTheRest() {
        let html = #"""
        <p>Hi</p><img src="https://cdn.example.com/a.png" width="300">
        <img src="https://t.example.com/1.gif" width="1" height="1">
        <img src="https://t.example.com/2.gif" style="display:none">
        <a href="https://x.example.com"><img src="https://cdn.example.com/b.png" alt="B"></a>
        <img src="https://u1.ct.sendgrid.net/wf/open?x=1">
        """#
        let result = Trackers.strip(html)
        #expect(result.count == 3)
        #expect(result.html.contains("a.png") && result.html.contains("b.png") && result.html.contains("<p>Hi</p>"))
        #expect(result.html.contains(#"<a href="https://x.example.com">"#))
        #expect(!result.html.contains("t.example.com") && !result.html.contains("sendgrid"))
    }

    @Test func aGreaterThanInsideAQuotedValueDoesNotCutTheTag() {
        let html = #"<img alt="a > b" src="https://t.example.com/1.gif" width="1" height="1">after"#
        let result = Trackers.strip(html)
        #expect(result.count == 1 && result.html == "after")
    }

    @Test func noImagesIsUntouched() {
        let html = "<p>Just words</p>"
        #expect(Trackers.strip(html) == Trackers.Result(html: html, count: 0))
    }

    @Test func theNoteIsQuietAndSingularForOne() {
        #expect(Trackers.note(0) == nil)
        #expect(Trackers.note(1) == "Blocked 1 tracker")
        #expect(Trackers.note(2) == "Blocked 2 trackers")
    }

    @Test func theSampleNewslettersCarryTheTrackersTheStillCounts() {
        #expect(Trackers.strip(SampleMailService.sampleNewsletterWithTrackers).count == 2)
        #expect(Trackers.strip(SampleMailService.sampleNewsletterWithPicture).count == 1)
        #expect(Trackers.strip(SampleMailService.sampleNewsletterWithPicture).html.contains("whats-new.png"))
    }
}

@MainActor
@Suite(.serialized) struct TrackersInTheEmail {
    private let key = "\(SampleMailService.freelance.id)/bulk-1"

    private func open(_ html: String) async -> AppModel {
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        sample.setBodyHTML(html, threadKey: key, messageID: "bulk-1-1")
        let model = AppModel(service: SpyService(sample), clock: { snapshotNow })
        model.openURL = { _ in }
        model.autoDraft = false
        model.apply(sample.current)
        model.open(key)
        for _ in 0..<400 where model.htmlPages["bulk-1-1"] == nil { try? await Task.sleep(for: .milliseconds(5)) }
        return model
    }

    @Test func picturesLoadYetTrackersAreGoneAndCounted() async {
        let model = await open(SampleMailService.sampleNewsletterWithTrackers)
        #expect(model.preferences.remoteImages == .load, "the default is untouched")
        let page = model.page(for: "bulk-1-1", in: key) ?? ""
        #expect(page.contains("img-src https: data:"))
        #expect(page.contains("whats-new.png"), "the real picture is still there")
        #expect(!page.contains("sendgrid") && !page.contains("track.figma.example"))
        #expect(model.trackersBlocked("bulk-1-1") == 2)
        #expect(!model.picturesOff("bulk-1-1", in: key))
    }

    @Test func noTrackersNoNote() async {
        let model = await open(SampleMailService.sampleNewsletter.replacingOccurrences(of: #"<img src="https://track.figma.example/open.gif" width="1" height="1">"#, with: ""))
        #expect(model.trackersBlocked("bulk-1-1") == 0)
    }

    @Test func aPageWhoseOnlyWebPictureWasATrackerHasNoPicturesToKeepOff() async {
        let html = SampleMailService.sampleNewsletter.replacingOccurrences(of: "<img src=\"https://track.figma.example/open.gif\" width=\"1\" height=\"1\">",
                                                                          with: #"<img src="https://u1.ct.sendgrid.net/wf/open?x=1" width="30" height="30">"#)
        let model = await open(html)
        model.preferences.remoteImages = .block
        #expect(model.trackersBlocked("bulk-1-1") == 1)
        #expect(!model.picturesOff("bulk-1-1", in: key), "nothing real is being held back")
    }

    @Test func turningBlockingOffBringsTheOriginalPageBack() async {
        let model = await open(SampleMailService.sampleNewsletterWithTrackers)
        Trackers.isBlocking = { false }
        defer { Trackers.isBlocking = { true } }
        #expect(model.trackersBlocked("bulk-1-1") == 0)
        #expect(model.page(for: "bulk-1-1", in: key)?.contains("sendgrid") == true)
    }
}
