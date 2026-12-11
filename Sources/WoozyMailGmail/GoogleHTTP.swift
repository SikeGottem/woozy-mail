// The small HTTP seam for Google OAuth, Gmail API and Google Calendar API calls; the live sender uses an ephemeral TLS 1.2+ URLSession with a same-origin redirect guard and never logs tokens or bodies.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import WoozyMailCore

public struct GoogleHTTPRequest: Hashable, Sendable {
    public var method: String
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(method: String, url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }

    public var bodyString: String { body.map { String(decoding: $0, as: UTF8.self) } ?? "" }
}

public struct GoogleHTTPResponse: Hashable, Sendable {
    public var status: Int
    /// Header names lowercased.
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        self.body = body
    }

    public init(status: Int, headers: [String: String] = [:], json: String) {
        self.init(status: status, headers: headers, body: Data(json.utf8))
    }

    public func header(_ name: String) -> String? { headers[name.lowercased()] }
    public var isSuccess: Bool { (200..<300).contains(status) }
}

public protocol GoogleHTTPSending: Sendable {
    func send(_ request: GoogleHTTPRequest) async throws -> GoogleHTTPResponse
}

/// Blocks cross-origin or non-HTTPS redirects so OAuth Bearer tokens can never leak to third-party hosts.
private final class GoogleSameOriginRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = task.originalRequest?.url, let to = request.url,
              to.scheme?.lowercased() == "https",
              to.host?.lowercased() == from.host?.lowercased(),
              to.port == from.port else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// Owns a `URLSession` and invalidates it on deallocation so custom-timeout instances never leak their delegate or queues.
private final class GoogleURLSessionBox: @unchecked Sendable {
    let session: URLSession
    private let ownsLifecycle: Bool

    static let sharedDefault: GoogleURLSessionBox = GoogleURLSessionBox(timeout: 30, ownsLifecycle: false)

    init(timeout: TimeInterval, ownsLifecycle: Bool) {
        self.ownsLifecycle = ownsLifecycle
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = max(timeout * 4, 120)
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        #if !canImport(FoundationNetworking)
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        #endif
        self.session = URLSession(configuration: config, delegate: GoogleSameOriginRedirectGuard(), delegateQueue: nil)
    }

    deinit {
        if ownsLifecycle {
            session.finishTasksAndInvalidate()
        }
    }
}

/// Live Google HTTP transport: ephemeral (no cookies or disk cache), TLS 1.2+, same-origin redirect guard.
public struct GoogleURLSessionHTTP: GoogleHTTPSending {
    private let sessionBox: GoogleURLSessionBox
    var session: URLSession { sessionBox.session }

    public init(timeout: TimeInterval = 30) {
        if timeout == 30 {
            self.sessionBox = .sharedDefault
        } else {
            self.sessionBox = GoogleURLSessionBox(timeout: timeout, ownsLifecycle: true)
        }
    }

    public func send(_ request: GoogleHTTPRequest) async throws -> GoogleHTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        urlRequest.httpBody = request.body
        let data: Data
        let response: URLResponse
        do {
            #if canImport(FoundationNetworking)
            (data, response) = try await sendTask(urlRequest)
            #else
            (data, response) = try await session.data(for: urlRequest)
            #endif
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                throw CancellationError()
            }
            let partWay = (error as? URLError).map { [.timedOut, .networkConnectionLost].contains($0.code) } ?? false
            throw MailError("Could not reach Google: \(error.localizedDescription)", noAnswer: partWay)
        }
        guard let http = response as? HTTPURLResponse else {
            throw MailError("Google sent back something that is not HTTP.")
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            headers[String(describing: key).lowercased()] = String(describing: value)
        }
        return GoogleHTTPResponse(status: http.statusCode, headers: headers, body: data)
    }

    #if canImport(FoundationNetworking)
    /// Bridges `URLSession.dataTask(with:completionHandler:)` to async/await on platforms where `FoundationNetworking`
    /// lacks the native `async` `data(for:)` API, preserving task cancellation and single-resume guarantees.
    private func sendTask(_ urlRequest: URLRequest) async throws -> (Data, URLResponse) {
        final class State: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
            private var task: URLSessionDataTask?
            private var finished = false
            private var early: Result<(Data, URLResponse), Error>?

            func start(task: URLSessionDataTask, continuation: CheckedContinuation<(Data, URLResponse), Error>) {
                let immediate: Result<(Data, URLResponse), Error>? = lock.withLock {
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

            func finish(_ result: Result<(Data, URLResponse), Error>) {
                let waiting: CheckedContinuation<(Data, URLResponse), Error>? = lock.withLock {
                    guard !finished else { return nil }
                    finished = true
                    let c = continuation
                    continuation = nil
                    task = nil
                    if c == nil { early = result }
                    return c
                }
                waiting?.resume(with: result)
            }

            func cancel() {
                let (waiting, active): (CheckedContinuation<(Data, URLResponse), Error>?, URLSessionDataTask?) = lock.withLock {
                    guard !finished else { return (nil, nil) }
                    finished = true
                    let c = continuation
                    let t = task
                    continuation = nil
                    task = nil
                    if c == nil { early = .failure(CancellationError()) }
                    return (c, t)
                }
                active?.cancel()
                waiting?.resume(throwing: CancellationError())
            }
        }

        let state = State()
        let task = session.dataTask(with: urlRequest) { data, response, error in
            if let error {
                state.finish(.failure(error))
                return
            }
            guard let response else {
                state.finish(.failure(URLError(.badServerResponse)))
                return
            }
            state.finish(.success((data ?? Data(), response)))
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.start(task: task, continuation: continuation)
            }
        } onCancel: {
            state.cancel()
        }
    }
    #endif
}

/// Strict RFC 3986 URL query and form encoding for Google APIs.
public enum GoogleURLBuilder {
    private static let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    public static func url(_ base: String, _ query: [(String, String)] = []) -> URL {
        guard !query.isEmpty else { return URL(string: base)! }
        let joined = query.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
        return URL(string: base + "?" + joined)!
    }

    public static func form(_ fields: [(String, String)]) -> Data {
        Data(fields.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&").utf8)
    }
}
