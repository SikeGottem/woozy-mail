// Tests the link check (words that name another site, punycode, raw IPs, subdomains), the hover line, and that a click either opens at once or waits for Open anyway.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

@Suite struct LinkSafetyChecks {
    private func warns(_ shown: String?, _ link: String) -> Bool { LinkSafety.warning(shown: shown, url: URL(string: link)!) != nil }

    @Test func aSubdomainOfTheSameSiteIsFine() {
        #expect(!warns("example.com", "https://mail.example.com/x"))
        #expect(!warns("www.example.com/sale", "https://example.com/other"))
        #expect(!warns("https://example.com", "https://EXAMPLE.com./path:"), "case and a trailing dot do not matter")
        #expect(!warns("example.com", "https://example.com:8443/x"), "a port does not matter")
    }

    @Test func anotherSiteWarnsAndNamesBoth() {
        let warning = LinkSafety.warning(shown: "example.com", url: URL(string: "https://example.co/login")!)
        #expect(warning?.realHost == "example.co")
        #expect(warning?.shownHost == "example.com")
        #expect(warning?.sentence == "This link goes to example.co, not example.com.")
        #expect(warns("paypal.example.com/account", "https://paypal.example.org/account"))
        #expect(warns("https://example.com", "http://example.com.evil.example.org/"), "a lookalike that only starts with the name")
    }

    @Test func theRealHostIsNeverTheOneBeforeAnAtSign() {
        let url = URL(string: "https://example.com@evil.example.org/")!
        #expect(LinkSafety.realHost(of: url) == "evil.example.org")
        #expect(LinkSafety.warning(shown: "example.com", url: url)?.realHost == "evil.example.org")
    }

    @Test func countryEndingsKeepOneMoreLabel() {
        #expect(LinkSafety.registrableDomain("shop.example.co.uk") == "example.co.uk")
        #expect(LinkSafety.registrableDomain("a.b.example.com.au") == "example.com.au")
        #expect(LinkSafety.registrableDomain("mail.example.com") == "example.com")
        #expect(!warns("example.co.uk", "https://shop.example.co.uk/"))
        #expect(warns("example.co.uk", "https://other.co.uk/"), "co.uk alone is not one owner's site")
    }

    @Test func wordsThatNameNoSiteNeverWarn() {
        for words in ["Click here", "Mr. Smith", "v2.0", "report.pdf", "Read more.", "Unsubscribe", "", "see example.com now", "3.5"] {
            #expect(!warns(words, "https://tracker.example.org/r/1"), "\(words)")
        }
        #expect(!warns(nil, "https://tracker.example.org/r/1"))
    }

    @Test func punycodeAndRawAddressesWarnWithoutAnyWords() {
        #expect(warns("Open your account", "https://xn--pple-43d.example/login"))
        #expect(warns("Open your account", "http://192.0.2.7/login"))
        #expect(warns(nil, "http://[2001:db8::1]/x"))
        #expect(warns(nil, "http://3232235777/x"))
        #expect(LinkSafety.warning(shown: nil, url: URL(string: "https://xn--pple-43d.example/")!)?.sentence.contains("xn--pple-43d.example") == true)
        #expect(!warns("Open your account", "https://192.example.com/login"), "a name that starts with digits is a name")
        #expect(warns("Open your account", "http://127.1/login"), "shorthand IPv4 warns")
        #expect(warns("Open your account", "http://0177.0.0.1/login"), "octal IPv4 warns")
        #expect(warns("pay\u{200B}pal.com", "https://evil.example.org/login"), "zero-width spaces cannot hide spoofed domain")
    }

    @Test func mailtoAndOtherSchemesAreNotChecked() {
        #expect(!warns("example.com", "mailto:someone@example.org"))
        #expect(!warns("example.com", "ftp://example.org/"))
    }

    @Test func theHoverLineIsHostAndShortenedPath() {
        #expect(LinkSafety.hoverLine(for: URL(string: "https://Example.com/sale/winter?utm_source=a&id=9")!) == "example.com/sale/winter?…")
        #expect(LinkSafety.hoverLine(for: URL(string: "https://example.com/")!) == "example.com")
        #expect(LinkSafety.hoverLine(for: URL(string: "mailto:sam@example.org?subject=hi")!) == "mailto:sam@example.org")
        let long = LinkSafety.hoverLine(for: URL(string: "https://example.com/" + String(repeating: "a", count: 200))!)
        #expect(long.count == 64 && long.hasSuffix("…"))
    }
}

@MainActor @Suite(.serialized) struct LinkClicks {
    @Test func anOrdinaryLinkOpensAtOnce() {
        nonisolated(unsafe) var opened: [URL] = []
        LinkStatus.opener = { opened.append($0) }
        LinkStatus.shared.clicked(URL(string: "https://mail.example.com/x")!, shown: "example.com")
        #expect(opened.count == 1)
        #expect(LinkStatus.shared.pending == nil)
        LinkStatus.opener = { _ in }
    }

    @Test func aMismatchWaitsForOpenAnywayAndCancelOpensNothing() {
        nonisolated(unsafe) var opened: [URL] = []
        LinkStatus.opener = { opened.append($0) }
        let url = URL(string: "https://example.co/x")!
        LinkStatus.shared.clicked(url, shown: "example.com")
        #expect(opened.isEmpty)
        #expect(LinkStatus.shared.pending?.url == url)
        LinkStatus.shared.cancel()
        #expect(opened.isEmpty && LinkStatus.shared.pending == nil)
        LinkStatus.shared.clicked(url, shown: "example.com")
        LinkStatus.shared.openAnyway()
        #expect(opened == [url] && LinkStatus.shared.pending == nil)
        LinkStatus.opener = { _ in }
    }

    @Test func plainTextFindsTheWordsOfALink() {
        let pieces = BodyText.pieces("See [example.com](https://example.co/a) today")
        #expect(pieces.firstNamed(URL(string: "https://example.co/a")!) == "example.com")
        #expect(pieces.firstNamed(URL(string: "https://example.org/")!) == nil)
    }
}
