// The network behind the event page reader: a name resolver and a one-request fetcher with no cookies, cache, credentials or automatic redirects, each behind a small protocol so tests never touch the network.
import Dispatch
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(Windows)
import WinSDK
#endif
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

#if os(Windows)
private enum WinSockRuntime {
    static let initialized: Bool = {
        var data = WSADATA()
        return WSAStartup(WORD(0x0202), &data) == 0
    }()
}
#endif

/// Resolves names with the system resolver (`getaddrinfo`), off the caller's thread. A lookup cannot be cancelled once it
/// has started; the reader's overall deadline stops waiting for it instead.
struct SystemResolver: HostResolving {
    func addresses(for host: String) async throws -> [IPAddress] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                #if os(Windows)
                guard WinSockRuntime.initialized else {
                    continuation.resume(throwing: MailError("The page could not be reached."))
                    return
                }
                var hints = ADDRINFOA()
                hints.ai_family = AF_UNSPEC
                hints.ai_socktype = SOCK_STREAM
                var list: UnsafeMutablePointer<ADDRINFOA>?
                let status = getaddrinfo(host, "443", &hints, &list)
                guard status == 0, let first = list else {
                    continuation.resume(throwing: MailError("The page could not be reached."))
                    return
                }
                defer { freeaddrinfo(first) }
                var found: [IPAddress] = []
                var cursor: UnsafeMutablePointer<ADDRINFOA>? = first
                while let entry = cursor {
                    if let raw = entry.pointee.ai_addr {
                        switch Int32(raw.pointee.sa_family) {
                        case AF_INET:
                            let bytes = raw.withMemoryRebound(to: SOCKADDR_IN.self, capacity: 1) { pointer in
                                withUnsafeBytes(of: pointer.pointee.sin_addr) { Array($0) }
                            }
                            if let address = IPAddress(bytes: bytes) { found.append(address) }
                        case AF_INET6:
                            let bytes = raw.withMemoryRebound(to: SOCKADDR_IN6.self, capacity: 1) { pointer in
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
                #else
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
                #endif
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
    var protocolClasses: [AnyClass]? = nil

    func fetch(_ url: URL, byteLimit: Int) async throws -> PageResponse {
        try Task.checkCancellation()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        #if !canImport(FoundationNetworking)
        configuration.waitsForConnectivity = false
        #endif
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpMaximumConnectionsPerHost = 1
        #if !canImport(FoundationNetworking)
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        #endif
        configuration.httpAdditionalHeaders = [
            "User-Agent": Self.userAgent,
            "Accept": "text/html,application/xhtml+xml;q=0.9",
            "Accept-Language": "en",
        ]
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        let delegate = BoundedPageDelegate(byteLimit: max(0, byteLimit))
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        // The session holds its delegate until it is invalidated, so it is always invalidated here.
        defer { session.invalidateAndCancel() }

        // Built fresh for every hop, so no Referer or earlier header is carried along.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false

        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(task: task, continuation: continuation)
            }
        } onCancel: {
            delegate.cancel()
        }
    }
}

/// Accumulates response body chunks up to `byteLimit`, refuses redirects and login prompts, and cancels the task as soon
/// as headers reject the response or the byte cap is reached. Only the server's TLS certificate check is left to the system.
private final class BoundedPageDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let byteLimit: Int
    private var continuation: CheckedContinuation<PageResponse, Error>?
    private var task: URLSessionDataTask?
    private var response: HTTPURLResponse?
    private var headers: [String: String] = [:]
    private var body = Data()
    private var finished = false
    private var early: Result<PageResponse, Error>?

    init(byteLimit: Int) {
        self.byteLimit = byteLimit
    }

    func start(task: URLSessionDataTask, continuation: CheckedContinuation<PageResponse, Error>) {
        let immediate: Result<PageResponse, Error>? = lock.withLock {
            if let early { return early }
            if Task.isCancelled {
                finished = true
                return .failure(CancellationError())
            }
            self.task = task
            self.continuation = continuation
            return nil
        }
        if let immediate {
            task.cancel()
            continuation.resume(with: immediate)
        } else {
            task.resume()
        }
    }

    func cancel() {
        let (waiting, active): (CheckedContinuation<PageResponse, Error>?, URLSessionDataTask?) = lock.withLock {
            guard !finished else { return (nil, nil) }
            finished = true
            let w = continuation
            let t = task
            continuation = nil
            task = nil
            if w == nil { early = .failure(CancellationError()) }
            return (w, t)
        }
        active?.cancel()
        waiting?.resume(throwing: CancellationError())
    }

    private func finish(_ result: Result<PageResponse, Error>, cancelTask: Bool = false) {
        let (waiting, active): (CheckedContinuation<PageResponse, Error>?, URLSessionDataTask?) = lock.withLock {
            guard !finished else { return (nil, nil) }
            finished = true
            let w = continuation
            let t = cancelTask ? task : nil
            continuation = nil
            task = nil
            if w == nil { early = result }
            return (w, t)
        }
        active?.cancel()
        waiting?.resume(with: result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never follow redirects automatically: return the 3xx headers immediately without reading its body.
        let lowerHeaders = Self.lowercaseHeaders(from: response)
        finish(.success(PageResponse(status: response.statusCode, headers: lowerHeaders, url: response.url)), cancelTask: true)
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        #if canImport(Darwin)
        let isServerTrust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        #else
        let isServerTrust = challenge.protectionSpace.authenticationMethod == "NSURLAuthenticationMethodServerTrust"
        #endif
        if isServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            finish(.failure(MailError("The page could not be reached.")))
            completionHandler(.cancel)
            return
        }
        let lowerHeaders = Self.lowercaseHeaders(from: http)
        // A redirect, an error or anything that is not a web page is answered from its headers alone; its body is never read.
        guard (200...299).contains(http.statusCode), PageContentType.isWebPage(lowerHeaders["content-type"]) else {
            finish(.success(PageResponse(status: http.statusCode, headers: lowerHeaders, url: http.url)))
            completionHandler(.cancel)
            return
        }
        guard byteLimit > 0 else {
            finish(.success(PageResponse(status: http.statusCode, headers: lowerHeaders, body: Data(), url: http.url)))
            completionHandler(.cancel)
            return
        }
        let alreadyDone = lock.withLock { () -> Bool in
            if finished { return true }
            self.response = http
            self.headers = lowerHeaders
            self.body.reserveCapacity(min(byteLimit, 256 * 1024))
            return false
        }
        completionHandler(alreadyDone ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Counted after decompression, so a small compressed body cannot swell past the limit.
        let reachedLimit: PageResponse? = lock.withLock {
            guard !finished, let http = response else { return nil }
            let remaining = byteLimit - body.count
            if remaining > 0 {
                if data.count <= remaining {
                    body.append(data)
                } else {
                    body.append(data.prefix(remaining))
                }
            }
            if body.count >= byteLimit {
                return PageResponse(status: http.statusCode, headers: headers, body: body, url: http.url)
            }
            return nil
        }
        if let reachedLimit {
            finish(.success(reachedLimit), cancelTask: true)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let outcome: Result<PageResponse, Error>? = lock.withLock {
            guard !finished else { return nil }
            if let error { return .failure(error) }
            guard let http = response else { return .failure(MailError("The page could not be reached.")) }
            return .success(PageResponse(status: http.statusCode, headers: headers, body: body, url: http.url))
        }
        if let outcome { finish(outcome) }
    }

    private static func lowercaseHeaders(from response: HTTPURLResponse) -> [String: String] {
        var lowerHeaders: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let key = key as? String, let value = value as? String { lowerHeaders[key.lowercased()] = value }
        }
        return lowerHeaders
    }
}
