// Test doubles for the Outlook tests: an HTTP sender that answers from canned routes and records requests, and a fake clock.
import Foundation
@testable import WoozyMailOutlook

/// Answers each request from the first route whose text appears in the decoded URL (and method, when given).
/// A route's responses are used in order; the last one repeats. Unmatched requests get a 599 so tests fail loudly.
final class FakeHTTP: HTTPSending, @unchecked Sendable {
    private struct Route { var method: String?; var match: String; var responses: [HTTPResponse]; var used = 0 }
    private let lock = NSLock()
    private var routes: [Route] = []
    private var log: [HTTPRequest] = []

    func on(_ method: String? = nil, _ match: String, _ responses: HTTPResponse...) {
        on(method, match, responses)
    }

    func on(_ method: String?, _ match: String, _ responses: [HTTPResponse]) {
        lock.lock(); defer { lock.unlock() }
        routes.append(Route(method: method, match: match, responses: responses))
    }

    var requests: [HTTPRequest] { lock.lock(); defer { lock.unlock() }; return log }

    func requests(matching text: String) -> [HTTPRequest] {
        requests.filter { ($0.url.absoluteString.removingPercentEncoding ?? $0.url.absoluteString).contains(text) }
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse { answer(request) }

    private func answer(_ request: HTTPRequest) -> HTTPResponse {
        lock.lock(); defer { lock.unlock() }
        log.append(request)
        let decoded = request.url.absoluteString.removingPercentEncoding ?? request.url.absoluteString
        guard let index = routes.firstIndex(where: { ($0.method == nil || $0.method == request.method) && decoded.contains($0.match) }) else {
            return HTTPResponse(status: 599, json: #"{"error":{"message":"no fake route for \#(request.method) \#(decoded)"}}"#)
        }
        let route = routes[index]
        let response = route.responses[min(route.used, route.responses.count - 1)]
        routes[index].used += 1
        return response
    }
}

/// A clock that only moves when the code under test sleeps (or a test moves it).
final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var slept: [TimeInterval] = []

    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { current = start }

    var now: Date { lock.lock(); defer { lock.unlock() }; return current }
    var sleeps: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return slept }

    func advance(_ seconds: TimeInterval) { lock.lock(); current += seconds; lock.unlock() }

    func sleep(_ seconds: TimeInterval) {
        lock.lock(); slept.append(seconds); current += seconds; lock.unlock()
    }
}

extension HTTPRequest {
    /// Form fields of an x-www-form-urlencoded body.
    var form: [String: String] {
        var fields: [String: String] = [:]
        for pair in bodyString.split(separator: "&") {
            let bits = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
            if bits.count == 2 { fields[bits[0]] = bits[1] }
        }
        return fields
    }

    var json: [String: Any] {
        (body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
    }
}

func makeAuth(_ http: FakeHTTP, clock: FakeClock, store: InMemoryTokenStore = InMemoryTokenStore()) -> OutlookAuth {
    OutlookAuth(clientID: "test-client", tenant: "organizations", http: http, store: store,
                now: { clock.now }, sleep: { clock.sleep($0) })
}
