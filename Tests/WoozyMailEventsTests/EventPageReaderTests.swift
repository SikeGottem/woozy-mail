// Tests for the event page reader's fetch rules through a fake fetcher: redirects, content types, the size cap, the deadline, errors and the page it returns.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import WoozyMailCore
@testable import WoozyMailEvents

struct EventPageReaderTests {
    private let start = URL(string: "https://events.example.com/gig")!

    @Test func followsARedirectAndReportsWhereItEnded() async throws {
        let fetcher = FakeFetcher([
            "https://events.example.com/gig": redirect(to: "https://tickets.example.org/e/42", status: 301),
            "https://tickets.example.org/e/42": page(structuredPage(#"{"@type":"Event","name":"Gig","startDate":"2026-12-01"}"#)),
        ])
        let resolver = FakeResolver()
        let read = try await reader(fetcher, resolver).read(start)
        #expect(read.url.absoluteString == "https://tickets.example.org/e/42")
        #expect(read.event?.source == read.url)
        #expect(resolver.lookedUp == ["events.example.com", "tickets.example.org"])
    }

    @Test func followsARelativeRedirect() async throws {
        let fetcher = FakeFetcher([
            "https://events.example.com/gig": redirect(to: "/gig/2026?x=1", status: 308),
            "https://events.example.com/gig/2026?x=1": page("<p>Moved</p>"),
        ])
        let read = try await reader(fetcher).read(start)
        #expect(read.text == "Moved")
    }

    @Test(arguments: ["http://events.example.com/gig", "https://localhost/", "https://192.168.1.1/admin", "https://intranet/",
                      "https://user:pw@events.example.com/", "https://events.example.com:8080/", "file:///etc/hosts"])
    func refusesARedirectToAnAddressItWouldNotFetch(_ location: String) async {
        let fetcher = FakeFetcher(["https://events.example.com/gig": redirect(to: location)])
        let message = await failure { try await reader(fetcher).read(start) }
        #expect(message == EventPageReader.refused.message)
        #expect(fetcher.requested.map(\.absoluteString) == ["https://events.example.com/gig"])
    }

    @Test func refusesARedirectToANameThatResolvesPrivately() async {
        let fetcher = FakeFetcher(["https://events.example.com/gig": redirect(to: "https://metadata.example.net/latest")])
        let resolver = FakeResolver(["metadata.example.net": ["169.254.169.254"]])
        let message = await failure { try await reader(fetcher, resolver).read(start) }
        #expect(message == EventPageReader.refused.message)
        #expect(fetcher.requested.count == 1)
    }

    @Test func followsFourRedirectsButNotFive() async throws {
        let four = FakeFetcher()
        for hop in 0..<4 { four.set("https://events.example.com/\(hop)", redirect(to: "https://events.example.com/\(hop + 1)")) }
        four.set("https://events.example.com/4", page("<p>Arrived</p>"))
        let read = try await reader(four).read(URL(string: "https://events.example.com/0")!)
        #expect(read.text == "Arrived")
        #expect(four.requested.count == 5)

        let five = FakeFetcher()
        for hop in 0..<5 { five.set("https://events.example.com/\(hop)", redirect(to: "https://events.example.com/\(hop + 1)")) }
        five.set("https://events.example.com/5", page("<p>Too far</p>"))
        let message = await failure { try await reader(five).read(URL(string: "https://events.example.com/0")!) }
        #expect(message == EventPageReader.tooManyRedirects.message)
        #expect(five.requested.count == 5)
        #expect(!five.requested.contains { $0.absoluteString.hasSuffix("/5") })
    }

    @Test func aRedirectWithNoLocationCannotBeReached() async {
        let fetcher = FakeFetcher(["https://events.example.com/gig": PageResponse(status: 302)])
        #expect(await failure { try await reader(fetcher).read(start) } == EventPageReader.unreachable.message)
    }

    @Test(arguments: ["application/json", "image/png", "application/pdf", "text/plain", "text/html-sandboxed", ""])
    func refusesAnythingButAWebPage(_ type: String) async {
        let fetcher = FakeFetcher(["https://events.example.com/gig": page("<p>Not really</p>", type: type)])
        #expect(await failure { try await reader(fetcher).read(start) } == EventPageReader.notAWebPage.message)
    }

    @Test func refusesAPageWithNoContentType() async {
        let fetcher = FakeFetcher(["https://events.example.com/gig": PageResponse(status: 200, body: Data("<p>x</p>".utf8))])
        #expect(await failure { try await reader(fetcher).read(start) } == EventPageReader.notAWebPage.message)
    }

    @Test(arguments: ["text/html", "TEXT/HTML; charset=UTF-8", "application/xhtml+xml", "application/xhtml+xml; charset=utf-8"])
    func acceptsHTMLAndXHTML(_ type: String) async throws {
        let fetcher = FakeFetcher(["https://events.example.com/gig": page("<p>Fine</p>", type: type)])
        #expect(try await reader(fetcher).read(start).text == "Fine")
    }

    @Test func readsNoMoreThanTwoMegabytes() async throws {
        let padding = String(repeating: "<p>filler words here</p>\n", count: EventPageReader.byteLimit / 24)
        let tail = structuredPage(#"{"@type":"Event","name":"Hidden past the cut","startDate":"2026-12-01"}"#) + "<p>TAILMARKER</p>"
        let html = "<html><body><p>Opening line</p>" + padding + tail
        #expect(html.utf8.count > EventPageReader.byteLimit)
        let fetcher = FakeFetcher(["https://events.example.com/gig": page(html)])
        let read = try await reader(fetcher).read(start)
        #expect(fetcher.byteLimits == [2 * 1024 * 1024])
        #expect(read.event == nil)
        #expect(read.text.hasPrefix("Opening line"))
        #expect(!read.text.contains("TAILMARKER"))
    }

    @Test func anErrorStatusCannotBeReachedAndNeverQuotesThePage() async {
        let fetcher = FakeFetcher(["https://events.example.com/gig": PageResponse(status: 500, headers: ["Content-Type": "text/html"],
                                                                                 body: Data("<p>SECRET STACK TRACE</p>".utf8))])
        let message = await failure { try await reader(fetcher).read(start) }
        #expect(message == EventPageReader.unreachable.message)
        #expect(message?.contains("SECRET") == false)
    }

    @Test func aNetworkTimeoutTookTooLong() async {
        let fetcher = FakeFetcher()
        fetcher.failure = URLError(.timedOut)
        #expect(await failure { try await reader(fetcher).read(start) } == EventPageReader.tooSlow.message)
    }

    @Test func anyOtherNetworkFailureCannotBeReached() async {
        let fetcher = FakeFetcher()
        fetcher.failure = URLError(.secureConnectionFailed)
        #expect(await failure { try await reader(fetcher).read(start) } == EventPageReader.unreachable.message)
    }

    @Test func theWholeReadHasADeadline() async {
        let fetcher = FakeFetcher(["https://events.example.com/gig": page("<p>Late</p>")])
        fetcher.delay = 5
        let began = Date()
        let message = await failure { try await reader(fetcher, timeLimit: 0.2).read(start) }
        #expect(message == EventPageReader.tooSlow.message)
        #expect(Date().timeIntervalSince(began) < 2)
    }

    @Test func aStuckNameLookupDoesNotHoldTheReadPastItsDeadline() async throws {
        let resolver = FakeResolver()
        resolver.stall = 2
        let fetcher = FakeFetcher()
        let began = Date()
        let message = await failure { try await reader(fetcher, resolver, timeLimit: 0.2).read(start) }
        #expect(message == EventPageReader.tooSlow.message)
        // Well before the lookup returns, with room for a busy machine.
        #expect(Date().timeIntervalSince(began) < 1.5)
        // Once the lookup finally returns, the abandoned read must not go on to fetch the page.
        try await Task.sleep(nanoseconds: 2_500_000_000)
        #expect(resolver.lookedUp == ["events.example.com"])
        #expect(fetcher.requested.isEmpty)
    }

    @Test func refusesAResponseFromSomewhereItDidNotAskFor() async {
        let fetcher = FakeFetcher(["https://events.example.com/gig": PageResponse(
            status: 200, headers: ["Content-Type": "text/html"], body: Data("<p>Metadata</p>".utf8),
            url: URL(string: "https://169.254.169.254/latest/meta-data")!)])
        #expect(await failure { try await reader(fetcher).read(start) } == EventPageReader.refused.message)

        let same = FakeFetcher(["https://events.example.com/gig": PageResponse(
            status: 200, headers: ["Content-Type": "text/html"], body: Data("<p>Fine</p>".utf8),
            url: URL(string: "https://EVENTS.example.com/gig")!)])
        #expect(await failure { try await reader(same).read(start) } == nil)
    }

    @Test func aPageWithNoEventGivesItsTitleAndWords() async throws {
        let html = "<html><head><title>Spring Fair &amp; Market</title></head><body><h1>Spring Fair</h1><p>Come along.</p></body></html>"
        let fetcher = FakeFetcher(["https://events.example.com/gig": page(html)])
        let read = try await reader(fetcher).read(start)
        #expect(read.event == nil)
        #expect(read.title == "Spring Fair & Market")
        #expect(read.text == "Spring Fair\nCome along.")
    }

    @Test func aPageWithAnEventGivesItInSydneyTime() async throws {
        let json = #"{"@context":"https://schema.org","@type":"MusicEvent","name":"Late Show","startDate":"2026-11-30T23:30:00Z","location":"The Basement, Sydney"}"#
        let fetcher = FakeFetcher(["https://events.example.com/gig": page(structuredPage(json))])
        let event = try #require(try await reader(fetcher).read(start).event)
        #expect(event == BriefEvent(title: "Late Show", date: "2026-12-01", time: "10:30", place: "The Basement, Sydney",
                                    quote: "Tuesday 1 December 2026, 10:30 am", source: start))
    }

    @Test func decodesTheCharsetTheHeaderNames() async throws {
        var body = Data("<p>Caf".utf8)
        body.append(0xE9)
        body.append(contentsOf: Array("</p>".utf8))
        let fetcher = FakeFetcher(["https://events.example.com/gig": PageResponse(status: 200, headers: ["Content-Type": "text/html; charset=windows-1252"], body: body)])
        #expect(try await reader(fetcher).read(start).text == "Café")
    }

    @Test func aPageCutPartwayThroughACharacterIsStillReadAsUTF8() {
        let body = Data("<p>Crème brûlée".utf8).dropLast(1)
        #expect(EventPageReader.decode(Data(body), charset: nil).hasPrefix("<p>Crème br"))
    }

    @Test func urlSessionPageFetcherStreamsChunksRespectsByteLimitAndRefusesRedirects() async throws {
        final class StubProtocol: URLProtocol, @unchecked Sendable {
            private static let lock = NSLock()
            nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse, [Data]))?

            static func setHandler(_ h: ((URLRequest) -> (HTTPURLResponse, [Data]))?) {
                lock.withLock { handler = h }
            }

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                guard let h = Self.lock.withLock({ Self.handler }) else {
                    client?.urlProtocol(self, didFailWithError: URLError(.unknown))
                    return
                }
                let (response, chunks) = h(request)
                #if canImport(Darwin)
                if (300...399).contains(response.statusCode),
                   let loc = response.value(forHTTPHeaderField: "Location"),
                   let target = URL(string: loc, relativeTo: request.url) {
                    client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
                    return
                }
                #endif
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                for chunk in chunks {
                    client?.urlProtocol(self, didLoad: chunk)
                }
                client?.urlProtocolDidFinishLoading(self)
            }

            override func stopLoading() {}
        }

        let fetcher = URLSessionPageFetcher(timeout: 5, protocolClasses: [StubProtocol.self])
        defer { StubProtocol.setHandler(nil) }

        // Multi-chunk HTML truncated cleanly at exact byteLimit.
        let htmlURL = URL(string: "https://events.example.com/big")!
        StubProtocol.setHandler { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/html; charset=utf-8"])!
            return (resp, [Data(repeating: UInt8(ascii: "A"), count: 60), Data(repeating: UInt8(ascii: "B"), count: 60), Data(repeating: UInt8(ascii: "C"), count: 60)])
        }
        let limited = try await fetcher.fetch(htmlURL, byteLimit: 100)
        #expect(limited.status == 200)
        #expect(limited.body.count == 100)
        #expect(limited.body == Data(repeating: UInt8(ascii: "A"), count: 60) + Data(repeating: UInt8(ascii: "B"), count: 40))

        // Redirect is handed back unfollowed with empty body.
        let redirURL = URL(string: "https://events.example.com/old")!
        StubProtocol.setHandler { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 302, httpVersion: "HTTP/1.1",
                                       headerFields: ["Location": "https://other.example.org/new", "Content-Type": "text/html"])!
            return (resp, [Data("should not be read".utf8)])
        }
        let redirected = try await fetcher.fetch(redirURL, byteLimit: 1024)
        #expect(redirected.status == 302)
        #expect(redirected.headers["location"] == "https://other.example.org/new")
        #expect(redirected.body.isEmpty)

        // Non-HTML content type is answered from headers alone without reading body.
        let pdfURL = URL(string: "https://events.example.com/file.pdf")!
        StubProtocol.setHandler { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/pdf"])!
            return (resp, [Data("%PDF-1.7".utf8)])
        }
        let nonHTML = try await fetcher.fetch(pdfURL, byteLimit: 1024)
        #expect(nonHTML.status == 200)
        #expect(nonHTML.body.isEmpty)
    }
}
