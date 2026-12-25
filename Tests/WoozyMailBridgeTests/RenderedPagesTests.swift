// Tests that a kept email page is given back only for the exact HTML and choices it was made from, and that few are kept.
import Testing
import WoozyMailCore
@testable import WoozyMailBridge

struct RenderedPagesTests {
    private let html = "<table><tr><td>Hello<script>alert(1)</script><img src=\"https://example.com/a.png\"></td></tr></table>"

    @Test func aPageIsRenderedOnceAndNeverMixedUp() {
        var pages = RenderedPages()
        let first = pages.page(messageID: "m1", html: html, loadRemoteImages: false, blockTrackers: true)
        #expect(first == BodyHTML.render(for: html, loadRemoteImages: false, blockTrackers: true))
        #expect(!first.sanitizedHtml.contains("alert(1)"))
        #expect(pages.page(messageID: "m1", html: html, loadRemoteImages: false, blockTrackers: true) == first)
        #expect(pages.renders == 1)

        // Pictures let in, trackers let in or other HTML: each is its own page.
        #expect(pages.page(messageID: "m1", html: html, loadRemoteImages: true, blockTrackers: true) == BodyHTML.render(for: html, loadRemoteImages: true, blockTrackers: true))
        _ = pages.page(messageID: "m1", html: html, loadRemoteImages: false, blockTrackers: false)
        #expect(pages.page(messageID: "m1", html: html + "<p>More</p>", loadRemoteImages: false, blockTrackers: true).sanitizedHtml.contains("More"))
        #expect(pages.renders == 4)
    }

    @Test func onlyTheLastFewAreKept() {
        var pages = RenderedPages()
        for number in 0..<100 { _ = pages.page(messageID: "m\(number)", html: html, loadRemoteImages: false, blockTrackers: true) }
        #expect(pages.count == 40)
        _ = pages.page(messageID: "m99", html: html, loadRemoteImages: false, blockTrackers: true)
        #expect(pages.renders == 100)
        _ = pages.page(messageID: "m0", html: html, loadRemoteImages: false, blockTrackers: true)
        #expect(pages.renders == 101)
    }
}
