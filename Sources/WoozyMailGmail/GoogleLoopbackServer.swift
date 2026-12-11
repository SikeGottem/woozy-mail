// Ephemeral RFC 8252 loopback HTTP callback server (127.0.0.1:<random-port>/callback) backed by a POSIX AF_INET loopback socket + DispatchSource for reliable one-click "Continue with Google" OAuth.
import Darwin
import Foundation

public struct GoogleOAuthCallback: Hashable, Sendable {
    public var code: String?
    public var state: String?
    public var error: String?
    public var errorDescription: String?

    public init(code: String? = nil, state: String? = nil, error: String? = nil, errorDescription: String? = nil) {
        self.code = code
        self.state = state
        self.error = error
        self.errorDescription = errorDescription
    }
}

public protocol GoogleCallbackSession: Sendable {
    var redirectURI: String { get }
    func waitForCallback(expectedState: String) async throws -> GoogleOAuthCallback
    func cancel()
}

/// Starts a single-use TCP listener bound strictly to IPv4 loopback (127.0.0.1) on an ephemeral OS-assigned port.
public final class GoogleLoopbackServer: GoogleCallbackSession, @unchecked Sendable {
    public let port: UInt16
    public var redirectURI: String { "http://127.0.0.1:\(port)/callback" }

    private let listenFD: Int32
    private let source: DispatchSourceRead
    private let queue = DispatchQueue(label: "com.woozy.mail.google-oauth-loopback")
    private let lock = NSLock()
    private var expectedState: String?
    private var continuation: CheckedContinuation<GoogleOAuthCallback, Error>?
    private var bufferedResult: Result<GoogleOAuthCallback, Error>?
    private var stopped = false

    private init(fd: Int32, port: UInt16) {
        self.listenFD = fd
        self.port = port
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        self.source = source
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        source.resume()
    }

    deinit {
        cancel()
    }

    /// Binds to 127.0.0.1 on an available ephemeral port chosen by macOS.
    public static func start() async throws -> GoogleLoopbackServer {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw GoogleAuthError.loopbackFailed(Self.errnoMessage("socket"))
        }

        var closedOnError = true
        defer { if closedOnError { Darwin.close(fd) } }

        var one: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)

        let bindResult: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            throw GoogleAuthError.loopbackFailed(Self.errnoMessage("bind"))
        }

        guard Darwin.listen(fd, 8) == 0 else {
            throw GoogleAuthError.loopbackFailed(Self.errnoMessage("listen"))
        }

        var bound = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult: Int32 = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &boundLen)
            }
        }
        guard nameResult == 0 else {
            throw GoogleAuthError.loopbackFailed(Self.errnoMessage("getsockname"))
        }

        let assignedPort = UInt16(bigEndian: bound.sin_port)
        guard assignedPort > 0 else {
            throw GoogleAuthError.loopbackFailed("macOS didn't assign a local callback port.")
        }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        closedOnError = false
        return GoogleLoopbackServer(fd: fd, port: assignedPort)
    }

    public func waitForCallback(expectedState: String) async throws -> GoogleOAuthCallback {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<GoogleOAuthCallback, Error>) in
                let immediate: Result<GoogleOAuthCallback, Error>? = lock.withLock {
                    self.expectedState = expectedState
                    if let buffered = bufferedResult {
                        bufferedResult = nil
                        return buffered
                    }
                    if stopped {
                        return .failure(CancellationError())
                    }
                    self.continuation = continuation
                    return nil
                }
                if let immediate {
                    continuation.resume(with: immediate)
                }
            }
        } onCancel: {
            self.cancel()
        }
    }

    public func cancel() {
        finish(with: .failure(CancellationError()))
    }

    private func finish(with result: Result<GoogleOAuthCallback, Error>) {
        let pending: CheckedContinuation<GoogleOAuthCallback, Error>? = lock.withLock {
            guard !stopped else { return nil }
            stopped = true
            let cont = continuation
            continuation = nil
            if cont == nil { bufferedResult = result }
            return cont
        }
        source.cancel()
        pending?.resume(with: result)
    }

    private func acceptPendingConnections() {
        while true {
            let isStopped = lock.withLock { stopped }
            if isStopped { return }
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                return
            }
            handleClient(clientFD)
        }
    }

    private func handleClient(_ clientFD: Int32) {
        defer {
            Darwin.shutdown(clientFD, SHUT_RDWR)
            Darwin.close(clientFD)
        }

        // macOS accepted sockets inherit O_NONBLOCK from the listener; clear it so recv() waits cleanly up to SO_RCVTIMEO.
        let clientFlags = Darwin.fcntl(clientFD, F_GETFL, 0)
        if clientFlags >= 0 {
            _ = Darwin.fcntl(clientFD, F_SETFL, clientFlags & ~O_NONBLOCK)
        }

        var one: Int32 = 1
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var requestData = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while requestData.count < 16_384 {
            let n = Darwin.recv(clientFD, &buffer, buffer.count, 0)
            if n <= 0 { break }
            requestData.append(buffer, count: n)
            if requestData.range(of: Data("\r\n\r\n".utf8)) != nil
                || requestData.range(of: Data("\n\n".utf8)) != nil {
                break
            }
        }

        guard let requestText = String(data: requestData, encoding: .utf8),
              let parsed = Self.parseHTTPRequest(requestText) else {
            sendResponse(clientFD, status: "400 Bad Request", html: Self.htmlPage(
                title: "Sign-in link couldn't be read",
                body: "Please return to Woozy Mail and try again.",
                ok: false
            ))
            return
        }

        // Ignore browser favicon/preflight requests without ending the wait.
        if parsed.path != "/callback" {
            sendResponse(clientFD, status: "404 Not Found", html: "<!doctype html><title>Not Found</title>")
            return
        }

        let expected = lock.withLock { expectedState }
        if let expected, parsed.callback.state != expected {
            sendResponse(clientFD, status: "400 Bad Request", html: Self.htmlPage(
                title: "Sign-in didn't match",
                body: "This browser reply didn't match the active Woozy Mail sign-in. Close this tab and try again.",
                ok: false
            ))
            finish(with: .failure(GoogleAuthError.stateMismatch))
            return
        }

        if let err = parsed.callback.error {
            let declined = err == "access_denied"
            sendResponse(clientFD, status: "200 OK", html: Self.htmlPage(
                title: declined ? "Sign-in cancelled" : "Google couldn't finish sign-in",
                body: declined ? "No account was connected. You can close this tab and return to Woozy Mail."
                               : "You can close this tab and check Woozy Mail for details.",
                ok: false
            ))
            finish(with: .success(parsed.callback))
            return
        }

        sendResponse(clientFD, status: "200 OK", html: Self.htmlPage(
            title: "Connected to Woozy Mail",
            body: "You're all set. You can close this tab and return to Woozy Mail.",
            ok: true
        ))
        finish(with: .success(parsed.callback))
    }

    private func sendResponse(_ clientFD: Int32, status: String, html: String) {
        let body = Data(html.utf8)
        let header = [
            "HTTP/1.1 \(status)",
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")
        var payload = Data(header.utf8)
        payload.append(body)
        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < payload.count {
                let n = Darwin.send(clientFD, base.advanced(by: sent), payload.count - sent, 0)
                if n <= 0 { break }
                sent += n
            }
        }
    }

    private static func errnoMessage(_ call: String) -> String {
        let code = Darwin.errno
        let msg = String(cString: Darwin.strerror(code))
        return "\(call) failed (errno \(code): \(msg))"
    }

    /// Parses the first line of an HTTP GET request (`GET /callback?code=...&state=... HTTP/1.1`).
    static func parseHTTPRequest(_ raw: String) -> (path: String, callback: GoogleOAuthCallback)? {
        guard let firstLine = raw.split(whereSeparator: \.isNewline).first else { return nil }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, parts[0].uppercased() == "GET" else { return nil }
        let target = String(parts[1])
        guard let components = URLComponents(string: "http://127.0.0.1" + target) else { return nil }
        var code: String?
        var state: String?
        var error: String?
        var errorDescription: String?
        for item in components.queryItems ?? [] {
            switch item.name {
            case "code": code = item.value
            case "state": state = item.value
            case "error": error = item.value
            case "error_description": errorDescription = item.value
            default: break
            }
        }
        return (components.path, GoogleOAuthCallback(code: code, state: state, error: error, errorDescription: errorDescription))
    }

    private static func htmlPage(title: String, body: String, ok: Bool) -> String {
        let badgeColor = ok ? "#16A34A" : "#DC2626"
        let mark = ok ? "&#10003;" : "&#10005;"
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(title) — Woozy Mail</title>
        <style>
          body { margin:0; min-height:100vh; display:grid; place-items:center; background:#F8F7F4; color:#1C1917; font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif; }
          @media (prefers-color-scheme:dark) { body { background:#141413; color:#F5F5F4; } .card { background:#1E1E1C; border-color:#2E2E2B; } p { color:#A8A29E; } }
          .card { max-width:420px; padding:32px; border-radius:16px; background:#FFFFFF; border:1px solid #E7E5E4; text-align:center; box-shadow:0 8px 30px rgba(0,0,0,0.06); }
          .badge { width:44px; height:44px; border-radius:999px; background:\(badgeColor); color:#FFF; font-size:22px; font-weight:700; display:inline-grid; place-items:center; margin-bottom:16px; }
          h1 { margin:0 0 8px; font-size:20px; font-weight:650; }
          p { margin:0; font-size:14px; line-height:1.5; color:#57534E; }
        </style>
        </head>
        <body>
          <div class="card">
            <div class="badge">\(mark)</div>
            <h1>\(title)</h1>
            <p>\(body)</p>
          </div>
        </body>
        </html>
        """
    }
}
