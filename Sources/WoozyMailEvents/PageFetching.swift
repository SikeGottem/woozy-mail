// The network behind the event page reader: a name resolver and a one-request fetcher with no cookies, cache, credentials or automatic redirects, each behind a small protocol so tests never touch the network.
import Foundation
import WoozyMailCore

/// Turns a host name into the addresses it points at.
protocol HostResolving: Sendable {
    /// Every address the name resolves to right now. Empty or throwing means it could not be resolved.
    func addresses(for host: String) async throws -> [IPAddress]
}

/// What one request gave back, before anything in it is trusted.
struct PageResponse: Sendable {
    var status: Int
    /// Header names in lower case.
    var headers: [String: String]
    /// At most the byte limit the request was made with. Empty for a redirect or a refused content type.
    var body: Data
    /// Where the response really came from, as the network layer reports it. The reader refuses one that is not the
    /// address it asked for, so a redirect followed behind its back can never be used.
    var url: URL?

    init(status: Int, headers: [String: String] = [:], body: Data = Data(), url: URL? = nil) {
        self.status = status
        self.url = url
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        self.body = body
    }

    var contentType: String? { headers["content-type"] }
}

/// Makes exactly one GET request. It never follows a redirect itself: a 3xx comes back as it is, so the reader can check
/// the new address before going there.
protocol PageFetching: Sendable {
    func fetch(_ url: URL, byteLimit: Int) async throws -> PageResponse
}

/// The only page types the reader accepts.
enum PageContentType {
    static func isWebPage(_ contentType: String?) -> Bool {
        guard let type = contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return type == "text/html" || type == "application/xhtml+xml"
    }

    /// The `charset` parameter of a Content-Type header, if it names one.
    static func charset(_ contentType: String?) -> String? {
        guard let contentType else { return nil }
        for part in contentType.split(separator: ";").dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, pair[0].lowercased() == "charset" {
                return pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased()
            }
        }
        return nil
    }
}

// MARK: Live

/// Resolves names with the system resolver (`getaddrinfo`), off the caller's thread. A lookup cannot be cancelled once it
/// has started; the reader's overall deadline stops waiting for it instead.
struct SystemResolver: HostResolving {
    func addresses(for host: String) async throws -> [IPAddress] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var hints = addrinfo()
                hints.ai_family = AF_UNSPEC
                hints.ai_socktype = SOCK_STREAM
                var list: UnsafeMutablePointer<addrinfo>?
                let status = getaddrinfo(host, "443", &hints, &list)
                guard status == 0, let first = list else {
                    continuation.resume(throwing: MailError("The page could not be reached."))
                    return
                }
                defer { freeaddrinfo(first) }
                var found: [IPAddress] = []
                var cursor: UnsafeMutablePointer<addrinfo>? = first
                while let entry = cursor {
                    if let raw = entry.pointee.ai_addr {
                        switch Int32(raw.pointee.sa_family) {
                        case AF_INET:
                            let bytes = raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                                withUnsafeBytes(of: pointer.pointee.sin_addr) { Array($0) }
                            }
                            if let address = IPAddress(bytes: bytes) { found.append(address) }
                        case AF_INET6:
                            let bytes = raw.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                                withUnsafeBytes(of: pointer.pointee.sin6_addr) { Array($0) }
                            }
                            if let address = IPAddress(bytes: bytes) { found.append(address) }
                        default:
                            break
                        }
                    }
                    cursor = entry.pointee.ai_next
                }
                continuation.resume(returning: found)
            }
        }
    }
}

/// One GET over a fresh ephemeral URLSession made for this request alone and thrown away after it: nothing is stored or
/// sent from any earlier visit, no password is ever offered, and redirects are handed back unfollowed.
struct URLSessionPageFetcher: PageFetching {
    /// A plain Safari-on-Mac string, so the request says nothing about who is asking.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    var timeout: TimeInterval

    func fetch(_ url: URL, byteLimit: Int) async throws -> PageResponse {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.httpAdditionalHeaders = [
            "User-Agent": Self.userAgent,
            "Accept": "text/html,application/xhtml+xml;q=0.9",
            "Accept-Language": "en",
        ]
        let delegate = LockedDownDelegate()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        // The session holds its delegate until it is invalidated, so it is always invalidated here.
        defer { session.invalidateAndCancel() }

        // Built fresh for every hop, so no Referer or earlier header is carried along.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw MailError("The page could not be reached.") }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String { headers[key.lowercased()] = value }
        }
        // A redirect, an error or anything that is not a web page is answered from its headers alone; its body is never read.
        guard (200...299).contains(http.statusCode), PageContentType.isWebPage(headers["content-type"]) else {
            bytes.task.cancel()
            return PageResponse(status: http.statusCode, headers: headers, url: http.url)
        }
        // Counted after decompression, so a small compressed body cannot swell past the limit.
        var body = Data()
        body.reserveCapacity(min(byteLimit, 256 * 1024))
        for try await byte in bytes {
            body.append(byte)
            if body.count >= byteLimit { break }
        }
        bytes.task.cancel()
        return PageResponse(status: http.statusCode, headers: headers, body: body, url: http.url)
    }
}

/// Refuses to follow redirects and answers no login prompt. Only the server's TLS certificate check is left to the system.
private final class LockedDownDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            return (.performDefaultHandling, nil)
        }
        return (.cancelAuthenticationChallenge, nil)
    }
}
