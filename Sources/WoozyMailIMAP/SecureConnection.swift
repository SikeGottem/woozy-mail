// One TCP connection to a mail server that is always secured with TLS (from the start, or by a required STARTTLS), checked against the system trust store, with timeouts and line reading.
import Foundation
import Security
import WoozyMailCore

/// How a server's certificate is judged. The app only ever uses `system`: the macOS trust store and the host name it dialled.
/// There is no "accept anyway". Tests build their own policy through `@testable`, trusting only the throwaway certificate they made.
struct TrustPolicy: Sendable {
    /// Returns nil when the certificate is trusted for `host`, else why not, in plain words.
    let evaluate: @Sendable (SecTrust, String) -> String?

    static let system = TrustPolicy { trust, host in
        SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
        var error: CFError?
        if SecTrustEvaluateWithError(trust, &error) { return nil }
        return "the certificate for \(host) isn't trusted by this Mac"
    }
}

/// Bytes on one connection. The task is created plain, and TLS starts at once (`tls`) or after STARTTLS (`startTLS`); nothing
/// may be written in the clear except what the caller marks as the pre-TLS handshake, and only before TLS has been asked for.
final class SecureConnection: @unchecked Sendable {
    let host: String
    let port: Int
    let timeout: TimeInterval
    private let session: URLSession
    private let task: URLSessionStreamTask
    private let checker: TrustChecker
    private var buffer = Data()
    private var tlsRequested = false
    private(set) var closed = false
    /// When the current exchange must be over, however slowly the server dribbles bytes. Nil: only the per-read timeout.
    private var deadline: Date?
    /// A longer wait for each read, for an answer a server may take a while to give (SMTP's reply to the final ".").
    private var readWait: TimeInterval?

    /// Opens the TCP connection. With `.tls` the TLS handshake starts before any byte is read or written.
    init(host: String, port: Int, security: ServerSecurity, timeout: TimeInterval, trust: TrustPolicy) {
        self.host = host
        self.port = port
        self.timeout = timeout
        checker = TrustChecker(host: host, policy: trust)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = max(timeout * 20, 600)
        // A session per connection: nothing about one server's TLS is shared with another, and every handshake is judged.
        session = URLSession(configuration: configuration, delegate: checker, delegateQueue: nil)
        task = session.streamTask(withHostName: host, port: port)
        task.resume()
        if security == .tls { startTLSNow() }
    }

    deinit { if !closed { session.invalidateAndCancel() } }

    /// True once TLS was started and the server's certificate passed the trust check.
    var isSecure: Bool { tlsRequested && checker.passed }

    /// Upgrades the connection after the server said yes to STARTTLS. Anything the server sent after that yes and before the
    /// handshake would be plain text a third party could have injected, so it is refused rather than read.
    func upgradeToTLS() throws {
        guard buffer.isEmpty else {
            close()
            throw MailError("The mail server sent unexpected data before the secure connection started, so Woozy Mail stopped.")
        }
        startTLSNow()
    }

    private func startTLSNow() {
        tlsRequested = true
        task.startSecureConnection()
    }

    static let writePiece = 64 * 1024

    /// Writes bytes. Refused unless TLS is on, except for the few plain words of the STARTTLS handshake (`beforeTLS`), which
    /// are themselves refused once TLS has been asked for.
    func write(_ data: Data, beforeTLS: Bool = false) async throws {
        if beforeTLS {
            guard !tlsRequested else { throw MailError("Woozy Mail refused to send that outside the secure connection.") }
        } else {
            // Once TLS is asked for, the stream sends nothing more until the handshake has finished and the certificate
            // passed; if it fails, nothing goes. Sign-in additionally waits for `isSecure`, which is only true after that.
            guard tlsRequested, checker.failure == nil else {
                throw MailError("The connection to \(host) isn't secure, so nothing was sent.")
            }
        }
        // In pieces, each with its own time limit: a big message on a slow link keeps going as long as it keeps moving.
        let task = self.task, timeout = self.timeout
        var offset = 0
        repeat {
            let piece = data.subdata(in: offset..<min(data.count, offset + Self.writePiece))
            do {
                try await bounded(timeout) { (done: @escaping @Sendable (Result<Void, Error>) -> Void) in
                    task.write(piece, timeout: timeout) { error in done(error.map { .failure($0) } ?? .success(())) }
                }
            } catch {
                throw mapped(error)
            }
            offset += piece.count
        } while offset < data.count
    }

    /// One line without its CRLF.
    func readLine(maxLength: Int = 100_000) async throws -> Data {
        while true {
            if let range = buffer.firstRange(of: Data([13, 10])) {
                let line = buffer[buffer.startIndex..<range.lowerBound]
                buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                return Data(line)
            }
            guard buffer.count <= maxLength else {
                // The stream can't be followed past a line not read: the connection is done with.
                close()
                throw MailError("The mail server sent a line far too long to read.")
            }
            try await fill()
        }
    }

    /// One line, but when it runs past `maxLength` its start is dropped while reading on to its end (up to `skipLimit`
    /// bytes in all), so the stream stays in step. `truncated` says so; `line` is then only the line's last part.
    func readLine(maxLength: Int, skipLimit: Int) async throws -> (line: Data, truncated: Bool) {
        var skipper = OverlongLine()
        while true {
            if let line = skipper.take(from: &buffer, maxLength: maxLength) { return line }
            guard skipper.skipped <= skipLimit else {
                close()
                throw MailError("The mail server sent a line far too long to read.")
            }
            try await fill()
        }
    }

    /// Exactly `count` bytes. A negative count is the server's mistake, refused rather than trusted.
    func read(count: Int) async throws -> Data {
        guard count >= 0 else { throw MailError("The mail server sent something Woozy Mail can't read.") }
        while buffer.count < count { try await fill() }
        let out = buffer.prefix(count)
        buffer.removeFirst(count)
        return Data(out)
    }

    /// Runs one exchange (a command and its whole answer) under an overall deadline, so a server sending a byte at a time,
    /// each inside the read timeout, can't keep the connection busy for ever.
    func within<T>(_ seconds: TimeInterval, _ body: () async throws -> T) async throws -> T {
        let outer = deadline
        let mine = Date().addingTimeInterval(seconds)
        deadline = outer.map { min($0, mine) } ?? mine
        defer { deadline = outer }
        return try await body()
    }

    /// Reads `count` bytes and drops them, without holding more than one read's worth at a time.
    func skip(count: Int) async throws {
        guard count >= 0 else { throw MailError("The mail server sent something Woozy Mail can't read.") }
        var left = count
        while left > 0 {
            if buffer.isEmpty { try await fill() }
            let take = min(left, buffer.count)
            buffer.removeFirst(take)
            left -= take
        }
    }

    /// Runs `body` with each read allowed `seconds` (and the whole of it `seconds` too).
    func patient<T>(_ seconds: TimeInterval, _ body: () async throws -> T) async throws -> T {
        let outer = readWait
        readWait = seconds
        defer { readWait = outer }
        return try await within(seconds, body)
    }

    /// True when bytes the caller has not read yet are waiting.
    var hasBufferedBytes: Bool { !buffer.isEmpty }

    func close() {
        guard !closed else { return }
        closed = true
        task.cancel()
        session.invalidateAndCancel()
    }

    private func fill() async throws {
        guard !closed else { throw MailError("The connection to \(host) is closed.") }
        var wait = readWait ?? timeout
        if let deadline {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else {
                close()
                throw MailError("\(host) took too long to answer.", noAnswer: true)
            }
            wait = min(wait, left)
        }
        let data: Data?
        let atEOF: Bool
        do {
            let task = self.task
            (data, atEOF) = try await bounded(wait) { (done: @escaping @Sendable (Result<(Data?, Bool), Error>) -> Void) in
                task.readData(ofMinLength: 1, maxLength: 65_536, timeout: wait) { data, eof, error in
                    done(error.map { .failure($0) } ?? .success((data, eof)))
                }
            }
        } catch {
            if let deadline, deadline.timeIntervalSinceNow <= 0 {
                close()
                throw MailError("\(host) took too long to answer.", noAnswer: true)
            }
            throw mapped(error)
        }
        if let data, !data.isEmpty { buffer.append(data); return }
        if atEOF {
            close()
            if let reason = checker.failure { throw MailError("Couldn't connect securely to \(host): \(reason).") }
            throw MailError("\(host) closed the connection.", noAnswer: true)
        }
    }

    private struct Expired: Error {}

    /// Runs one read or write through URLSession's completion handler, resumed exactly once: by the handler, or by a
    /// watchdog when `seconds` (plus a little) pass first. URLSession's own timeout does not always fire while a TLS handshake
    /// is stuck, and a cancelled stream task may call back more than once; this covers both. On expiry the task is cancelled.
    private func bounded<T: Sendable>(_ seconds: TimeInterval,
                                      _ start: (@escaping @Sendable (Result<T, Error>) -> Void) -> Void) async throws -> T {
        let once = Once()
        do {
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                DispatchQueue.global().asyncAfter(deadline: .now() + max(0.05, seconds + 0.5)) { [weak self] in
                    guard once.claim() else { return }
                    self?.cancelTask()
                    continuation.resume(throwing: Expired())
                }
                start { result in
                    guard once.claim() else { return }
                    continuation.resume(with: result)
                }
            }
        } catch is Expired {
            close()
            throw MailError("\(host) didn't answer in time.", noAnswer: true)
        }
    }

    private func cancelTask() { task.cancel() }

    /// The task's error in plain words. A refused certificate surfaces as "cancelled", so the trust checker's reason wins.
    private func mapped(_ error: Error) -> MailError {
        if let reason = checker.failure { return MailError("Couldn't connect securely to \(host): \(reason).") }
        if let mail = error as? MailError { return mail }
        let ns = error as NSError
        // TLS was asked for and the server never got as far as showing a certificate: it doesn't speak TLS there.
        if tlsRequested && !checker.passed && !(ns.domain == NSURLErrorDomain && [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorCannotConnectToHost].contains(ns.code)) {
            return MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
        }
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut:
                return MailError("\(host) didn't answer in time.", noAnswer: true)
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return MailError("Couldn't find the mail server \(host). Check its name.")
            case NSURLErrorCannotConnectToHost:
                return MailError("Couldn't connect to \(host) on port \(port). Check the server and port.")
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return MailError("Lost the connection to \(host). Check the internet connection.", noAnswer: true)
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorCancelled:
                return MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
            default: break
            }
        }
        if ns.domain == NSOSStatusErrorDomain || ns.domain == "kCFErrorDomainCFNetwork" {
            return MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
        }
        return MailError("Lost the connection to \(host).", noAnswer: true)
    }
}

/// Reads one line out of a buffer that grows read by read, dropping the start of a line that runs past `maxLength`.
/// The last `keep` bytes always stay: a line's end may be a literal marker like "{12345}" split across two reads, and if
/// its "{" were dropped the n bytes after it would be read as protocol lines, which a sender could fill with fake answers.
struct OverlongLine {
    /// Longer than any CR LF or literal marker ("{" + ten digits + "+}" is 13 bytes).
    static let keep = 32
    private(set) var skipped = 0
    private(set) var truncated = false

    /// The line, without its CR LF, when the buffer holds its end; else nil after trimming an overlong start.
    mutating func take(from buffer: inout Data, maxLength: Int) -> (line: Data, truncated: Bool)? {
        if let range = buffer.firstRange(of: Data([13, 10])) {
            let line = buffer[buffer.startIndex..<range.lowerBound]
            buffer.removeSubrange(buffer.startIndex..<range.upperBound)
            return (Data(line), truncated)
        }
        if buffer.count > max(maxLength, Self.keep) {
            let drop = buffer.count - Self.keep
            skipped += drop
            buffer.removeFirst(drop)
            truncated = true
        }
        return nil
    }
}

/// True for the first caller only.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false
    func claim() -> Bool { lock.withLock { if taken { return false }; taken = true; return true } }
}

/// Judges the server's certificate for one connection and remembers the outcome. Every other challenge is turned down: no
/// client certificate is offered and no password is ever given to URLSession.
private final class TrustChecker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let host: String
    let policy: TrustPolicy
    private let lock = NSLock()
    private var _passed = false
    private var _failure: String?

    init(host: String, policy: TrustPolicy) { self.host = host; self.policy = policy }

    var passed: Bool { lock.withLock { _passed } }
    var failure: String? { lock.withLock { _failure } }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.rejectProtectionSpace, nil)
            return
        }
        // Judged against the host this connection dialled, never a name the server offers.
        if let reason = policy.evaluate(trust, host) {
            lock.withLock { _failure = reason; _passed = false }
            completionHandler(.cancelAuthenticationChallenge, nil)
        } else {
            lock.withLock { _passed = true }
            completionHandler(.useCredential, URLCredential(trust: trust))
        }
    }
}
