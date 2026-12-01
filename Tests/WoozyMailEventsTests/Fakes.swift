// A fake page fetcher and a fake name resolver for the event page reader's tests, so no test ever touches the network.
import Foundation
import WoozyMailCore
@testable import WoozyMailEvents

/// Serves canned responses by exact address and records every address it was asked for.
final class FakeFetcher: PageFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: PageResponse]
    private var log: [URL] = []
    private var limits: [Int] = []
    var delay: TimeInterval = 0
    var failure: Error?

    init(_ responses: [String: PageResponse] = [:]) { self.responses = responses }

    var requested: [URL] { lock.withLock { log } }
    var byteLimits: [Int] { lock.withLock { limits } }

    func set(_ address: String, _ response: PageResponse) { lock.withLock { responses[address] = response } }

    func fetch(_ url: URL, byteLimit: Int) async throws -> PageResponse {
        let response: PageResponse? = lock.withLock {
            log.append(url)
            limits.append(byteLimit)
            return responses[url.absoluteString]
        }
        if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        if let failure { throw failure }
        return response ?? PageResponse(status: 404, headers: ["Content-Type": "text/html"], body: Data("Not here".utf8))
    }
}

/// Answers from a table, with an ordinary public address for any name not in it, and records every name looked up.
final class FakeResolver: HostResolving, @unchecked Sendable {
    static let publicAddress = "93.184.216.34"
    private let lock = NSLock()
    private let table: [String: [String]]
    private var log: [String] = []
    /// Blocks the calling thread like a stuck system lookup, ignoring cancellation.
    var stall: TimeInterval = 0

    init(_ table: [String: [String]] = [:]) { self.table = table }

    var lookedUp: [String] { lock.withLock { log } }

    func addresses(for host: String) async throws -> [IPAddress] {
        lock.withLock { log.append(host) }
        if stall > 0 {
            let seconds = stall
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async { Thread.sleep(forTimeInterval: seconds); done.resume() }
            }
        }
        return (table[host] ?? [Self.publicAddress]).compactMap(IPAddress.init)
    }
}

/// A 200 web page.
func page(_ html: String, type: String = "text/html; charset=utf-8") -> PageResponse {
    PageResponse(status: 200, headers: ["Content-Type": type], body: Data(html.utf8))
}

func redirect(to location: String, status: Int = 302) -> PageResponse {
    PageResponse(status: status, headers: ["Location": location])
}

/// A page whose only content is one JSON-LD block.
func structuredPage(_ json: String) -> String {
    "<html><head><title>Page</title><script type=\"application/ld+json\">\(json)</script></head><body><p>Hello</p></body></html>"
}

func reader(_ fetcher: FakeFetcher, _ resolver: FakeResolver = FakeResolver(), timeLimit: TimeInterval = 12) -> EventPageReader {
    EventPageReader(fetcher: fetcher, resolver: resolver, timeLimit: timeLimit)
}

/// The message of the MailError `work` throws, or nil when it throws none.
func failure(_ work: () async throws -> some Any) async -> String? {
    do {
        _ = try await work()
        return nil
    } catch let error as MailError {
        return error.message
    } catch {
        return "unexpected \(type(of: error))"
    }
}
