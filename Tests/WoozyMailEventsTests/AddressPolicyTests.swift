// Tests for which addresses the event page reader refuses before anything is fetched: scheme, credentials, port, IP literals, local names and private resolved addresses.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailEvents

struct AddressPolicyTests {
    /// Reads `address` with a fetcher that would serve a page there, and returns the error message, if any, along with
    /// whether the fetcher was ever called.
    private func attempt(_ address: String, resolver: FakeResolver = FakeResolver()) async -> (message: String?, fetched: Bool) {
        let fetcher = FakeFetcher()
        guard let url = URL(string: address) else { return ("unparseable", false) }
        let message = await failure { try await reader(fetcher, resolver).read(url) }
        return (message, !fetcher.requested.isEmpty)
    }

    @Test(arguments: ["http://events.example.com/", "ftp://events.example.com/file", "file:///etc/passwd", "javascript:alert(1)",
                      "data:text/html,<p>hi</p>", "ws://events.example.com/", "mailto:someone@example.com"])
    func refusesEverySchemeButHTTPS(_ address: String) async {
        let result = await attempt(address)
        #expect(result.message == EventPageReader.refused.message)
        #expect(!result.fetched)
    }

    @Test(arguments: ["https://user:secret@events.example.com/", "https://user@events.example.com/", "https://@events.example.com/",
                      "https://:secret@events.example.com/"])
    func refusesAUserOrPasswordInTheAddress(_ address: String) async {
        let result = await attempt(address)
        #expect(result.message == EventPageReader.refused.message)
        #expect(!result.fetched)
    }

    @Test(arguments: ["https://events.example.com:8443/", "https://events.example.com:80/", "https://events.example.com:22/",
                      "https://events.example.com:0/"])
    func refusesAnyPortButTheStandardOne(_ address: String) async {
        let result = await attempt(address)
        #expect(result.message == EventPageReader.refused.message)
        #expect(!result.fetched)
    }

    @Test func acceptsPort443AndNoPort() {
        #expect(AddressPolicy.checked(URL(string: "https://events.example.com:443/a")!) != nil)
        #expect(AddressPolicy.checked(URL(string: "https://events.example.com/a")!) != nil)
    }

    @Test(arguments: ["https://127.0.0.1/", "https://8.8.8.8/", "https://2130706433/", "https://0x7f000001/", "https://0x7F.0.0.1/",
                      "https://0177.0.0.1/", "https://127.1/", "https://10.1/", "https://[::1]/", "https://[::ffff:127.0.0.1]/",
                      "https://[2606:4700:4700::1111]/", "https://[fe80::1%25en0]/", "https://3232235777/"])
    func refusesHostsWrittenAsIPAddresses(_ address: String) async {
        let result = await attempt(address)
        #expect(result.message == EventPageReader.refused.message)
        #expect(!result.fetched)
    }

    @Test(arguments: ["https://localhost/", "https://LOCALHOST./", "https://intranet/", "https://intranet./", "https://printer.local/",
                      "https://printer.local./", "https://db.internal/", "https://nas.lan/", "https://router.home/",
                      "https://app.localhost/", "https://site.test/", "https://events.example.com.local/", "https://ex%61mple.com/",
                      "https://1.2.3.999/", "https://example.0x10/", "https:///nohost"])
    func refusesLocalOnlyAndSuspiciousNames(_ address: String) async {
        let result = await attempt(address)
        #expect(result.message == EventPageReader.refused.message)
        #expect(!result.fetched)
    }

    @Test(arguments: [
        "127.0.0.1", "127.255.255.254", "10.0.0.1", "10.255.255.255", "172.16.0.1", "172.31.255.255", "192.168.0.1",
        "192.168.255.255", "169.254.169.254", "100.64.0.1", "100.127.255.255", "0.0.0.0", "0.1.2.3", "224.0.0.1",
        "239.255.255.250", "255.255.255.255", "240.0.0.1",
    ])
    func refusesANameThatResolvesToAPrivateIPv4Address(_ address: String) async {
        let resolver = FakeResolver(["events.example.com": [address]])
        let result = await attempt("https://events.example.com/gig", resolver: resolver)
        #expect(result.message == EventPageReader.refused.message)
        #expect(!result.fetched)
        #expect(resolver.lookedUp == ["events.example.com"])
    }

    @Test(arguments: [
        "::1", "::", "fe80::1", "febf:ffff::1", "fc00::1", "fd12:3456:789a::1", "ff02::1", "ff05::2", "::ffff:127.0.0.1",
        "::ffff:10.0.0.1", "::ffff:192.168.1.1", "::ffff:169.254.169.254", "::ffff:100.64.0.1", "::ffff:0.0.0.0",
        "::127.0.0.1", "64:ff9b::a00:1", "2002:c0a8:101::1",
    ])
    func refusesANameThatResolvesToAPrivateIPv6Address(_ address: String) async {
        let resolver = FakeResolver(["events.example.com": [address]])
        let result = await attempt("https://events.example.com/gig", resolver: resolver)
        #expect(result.message == EventPageReader.refused.message)
        #expect(!result.fetched)
    }

    @Test func refusesWhenAnyOneOfSeveralAddressesIsPrivate() async {
        let resolver = FakeResolver(["events.example.com": ["93.184.216.34", "2606:2800:220:1::1", "10.0.0.5"]])
        let result = await attempt("https://events.example.com/", resolver: resolver)
        #expect(result.message == EventPageReader.refused.message)
        #expect(!result.fetched)
    }

    @Test func refusesAPublicLookingNameThatPointsAtThisMac() async {
        let resolver = FakeResolver(["127.0.0.1.nip.io": ["127.0.0.1"]])
        let result = await attempt("https://127.0.0.1.nip.io/", resolver: resolver)
        #expect(result.message == EventPageReader.refused.message)
        #expect(!result.fetched)
    }

    @Test func aNameThatDoesNotResolveCannotBeReached() async {
        let resolver = FakeResolver(["gone.example.com": []])
        let result = await attempt("https://gone.example.com/", resolver: resolver)
        #expect(result.message == EventPageReader.unreachable.message)
        #expect(!result.fetched)
    }

    @Test(arguments: ["93.184.216.34", "1.1.1.1", "172.32.0.1", "172.15.255.255", "100.128.0.1", "100.63.255.255", "192.169.0.1",
                      "169.255.0.1", "11.0.0.1", "223.255.255.254", "2606:2800:220:1::1", "2001:4860:4860::8888",
                      "::ffff:93.184.216.34"])
    func publicAddressesPass(_ address: String) {
        #expect(IPAddress(address)?.isPublic == true)
    }

    @Test func fetchesTheAddressRebuiltFromItsCheckedParts() async throws {
        let fetcher = FakeFetcher(["https://events.example.com/gig?id=7": page("<p>Gig</p>")])
        let read = try await reader(fetcher).read(URL(string: "HTTPS://Events.EXAMPLE.com.:443/gig?id=7#tickets")!)
        #expect(fetcher.requested.map(\.absoluteString) == ["https://events.example.com/gig?id=7"])
        #expect(read.url.absoluteString == "https://events.example.com/gig?id=7")
    }

    @Test(arguments: ["/a%", "/a%zz", "/%%", "/a b", "/café", "/[x]", "/a|b", "/a^b", "/{x}", "/a`b", "/?q=%zz&r=%", "/?q=a b|c",
                      "/%00", "/..%2f..%2fetc", "/?%%%", "/a%2"])
    func hostilePathsAndQueriesNeverTrap(_ tail: String) {
        // Whatever a link or a redirect's Location holds, checking it either refuses it or gives an address on the same host.
        let base = URL(string: "https://events.example.com/start")!
        for candidate in [URL(string: "https://events.example.com" + tail), URL(string: tail, relativeTo: base)?.absoluteURL] {
            guard let candidate else { continue }
            if let checked = AddressPolicy.checked(candidate) {
                #expect(checked.host() == "events.example.com")
                #expect(checked.scheme == "https")
            }
        }
    }

    @Test func internationalNamesAreFetchedInTheirASCIIForm() {
        #expect(AddressPolicy.checked(URL(string: "https://bücher.example/")!)?.host() == "xn--bcher-kva.example")
    }
}
