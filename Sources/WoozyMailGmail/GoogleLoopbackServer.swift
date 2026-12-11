// Ephemeral RFC 8252 loopback HTTP callback server (127.0.0.1:<random-port>/callback) using Apple's Network framework for one-click "Continue with Google" OAuth.
import Foundation
import Network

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

    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.woozy.mail.google-oauth-loopback")
    private let lock = NSLock()
    private var expectedState: String?
    private var continuation: CheckedContinuation<GoogleOAuthCallback, Error>?
    private var bufferedResult: Result<GoogleOAuthCallback, Error>?
    private var stopped = false

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
    }

    /// Binds to 127.0.0.1 on an available ephemeral port and waits until the listener is ready to accept connections.
    public static func start() async throws -> GoogleLoopbackServer {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        let queue = DispatchQueue(label: "com.woozy.mail.google-oauth-listener-start")

        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let resumed = LockedOnce()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let assigned = listener.port?.rawValue, assigned > 0 {
                        resumed.run { continuation.resume(returning: assigned) }
                    } else {
                        listener.cancel()
                        resumed.run { continuation.resume(throwing: GoogleAuthError.loopbackFailed("macOS didn't assign a local callback port.")) }
                    }
                case .failed(let err):
                    listener.cancel()
                    resumed.run { continuation.resume(throwing: GoogleAuthError.loopbackFailed(err.localizedDescription)) }
                case .cancelled:
                    resumed.run { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }

        let server = GoogleLoopbackServer(listener: listener, port: port)
        listener.stateUpdateHandler = { [weak server] state in
            if case .failed(let err) = state {
                server?.finish(with: .failure(GoogleAuthError.loopbackFailed(err.localizedDescription)))
            }
        }
        return server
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
        listener.cancel()
        pending?.resume(with: result)
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            guard let data, let requestText = String(data: data, encoding: .utf8),
                  let parsed = Self.parseHTTPRequest(requestText) else {
                self.sendResponse(connection, status: "400 Bad Request", html: Self.htmlPage(
                    title: "Sign-in link couldn't be read",
                    body: "Please return to Woozy Mail and try again.",
                    ok: false
                ))
                return
            }

            // Ignore browser preflight/favicon requests without ending the wait.
            if parsed.path != "/callback" {
                self.sendResponse(connection, status: "404 Not Found", html: "<!doctype html><title>Not Found</title>")
                return
            }

            let expected = self.lock.withLock { self.expectedState }
            if let expected, parsed.callback.state != expected {
                self.sendResponse(connection, status: "400 Bad Request", html: Self.htmlPage(
                    title: "Sign-in didn't match",
                    body: "This browser reply didn't match the active Woozy Mail sign-in. Close this tab and try again.",
                    ok: false
                ))
                self.finish(with: .failure(GoogleAuthError.stateMismatch))
                return
            }

            if let err = parsed.callback.error {
                let declined = err == "access_denied"
                self.sendResponse(connection, status: "200 OK", html: Self.htmlPage(
                    title: declined ? "Sign-in cancelled" : "Google couldn't finish sign-in",
                    body: declined ? "No account was connected. You can close this tab and return to Woozy Mail."
                                   : "You can close this tab and check Woozy Mail for details.",
                    ok: false
                ))
                self.finish(with: .success(parsed.callback))
                return
            }

            self.sendResponse(connection, status: "200 OK", html: Self.htmlPage(
                title: "Connected to Woozy Mail",
                body: "You're all set. You can close this tab and return to Woozy Mail.",
                ok: true
            ))
            self.finish(with: .success(parsed.callback))
        }
    }

    private func sendResponse(_ connection: NWConnection, status: String, html: String) {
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
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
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

private final class LockedOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        let shouldRun = lock.withLock {
            guard !done else { return false }
            done = true
            return true
        }
        if shouldRun { body() }
    }
}
