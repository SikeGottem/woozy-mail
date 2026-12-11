// Windows TLS 1.2+ TCP transport for SecureConnection using WinSock2, Win32 SChannel, and CryptoAPI system trust validation.
#if os(Windows)
import CWinSecurity
import Dispatch
import Foundation
import WinSDK
import WoozyMailCore

// MARK: - Win32 / SChannel / CryptoAPI constants (explicitly typed to avoid unimported C cast macros)

private let kInvalidSocket: SOCKET = ~SOCKET(0)
private let kSchannelPackageName: [WCHAR] = Array("Microsoft Unified Security Protocol Provider".utf16) + [0]
private let kCertChainPolicySSL = UnsafePointer<CChar>(bitPattern: 4)!       // (LPCSTR)4
private let kServerAuthOID = "1.3.6.1.5.5.7.3.1"                             // szOID_PKIX_KP_SERVER_AUTH
private let kSchannelShutdownToken: DWORD = 1                                // SCHANNEL_SHUTDOWN

private let kSPProtSSL2Client: DWORD  = 0x0000_0008
private let kSPProtSSL3Client: DWORD  = 0x0000_0020
private let kSPProtTLS10Client: DWORD = 0x0000_0080
private let kSPProtTLS11Client: DWORD = 0x0000_0200
private let kSPProtTLS12Client: DWORD = 0x0000_0800
private let kSPProtTLS13Client: DWORD = 0x0000_2000

private let kISCReqFlags: ULONG =
    ULONG(ISC_REQ_SEQUENCE_DETECT) |
    ULONG(ISC_REQ_REPLAY_DETECT) |
    ULONG(ISC_REQ_CONFIDENTIALITY) |
    ULONG(ISC_REQ_USE_SUPPLIED_CREDS) |
    ULONG(ISC_REQ_ALLOCATE_MEMORY) |
    ULONG(ISC_REQ_STREAM) |
    ULONG(ISC_REQ_MANUAL_CRED_VALIDATION)

private let kISCRetExtendedError: ULONG = 0x0000_4000

private let kSecEOK: SECURITY_STATUS                  = 0
private let kSecIContinueNeeded: SECURITY_STATUS      = 0x0009_0312
private let kSecIContextExpired: SECURITY_STATUS      = 0x0009_0317
private let kSecIRenegotiate: SECURITY_STATUS         = 0x0009_0321
private let kSecEUnsupportedFunction: SECURITY_STATUS = Int32(bitPattern: 0x8009_0302)
private let kSecEInvalidToken: SECURITY_STATUS        = Int32(bitPattern: 0x8009_0308)
private let kSecEIncompleteMessage: SECURITY_STATUS   = Int32(bitPattern: 0x8009_0318)

private let kCryptENoRevocationCheck: DWORD        = 0x8009_2012
private let kCryptERevocationOffline: DWORD        = 0x8009_2013
private let kCertTrustRevocationUnknown: DWORD     = 0x0000_0040
private let kCertTrustIsOfflineRevocation: DWORD   = 0x0100_0000
private let kCertChainPolicyIgnoreAllRevUnknownFlags: DWORD = 0x0000_0F00

private let kMaxHandshakeBufferBytes = 256 * 1024
private let kMaxEncryptedRecordBytes = 128 * 1024

private enum WinSockRuntime {
    static let initResult: Int32 = {
        var wsa = WSADATA()
        return WSAStartup(WORD(0x0202), &wsa)
    }()
}

// MARK: - TrustPolicy (Windows system trust store)

/// How a server's certificate is judged. The app only ever uses `system`: the Windows trust store and the host name it dialled.
/// There is no "accept anyway". Tests build their own policy through `@testable`, trusting only the throwaway certificate they made.
struct TrustPolicy: Sendable {
    /// Returns nil when the certificate is trusted for `host`, else why not, in plain words.
    let evaluate: @Sendable (UnsafePointer<CERT_CONTEXT>, String) -> String?

    static let system = TrustPolicy { cert, host in
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "the server host name is empty"
        }
        var oidBytes = Array(kServerAuthOID.utf8CString)
        let trusted: Bool = oidBytes.withUnsafeMutableBufferPointer { oidBuf in
            var oidPtr: UnsafeMutablePointer<CChar>? = oidBuf.baseAddress
            return withUnsafeMutablePointer(to: &oidPtr) { oidPtrPtr in
                var chainPara = CERT_CHAIN_PARA()
                chainPara.cbSize = DWORD(MemoryLayout<CERT_CHAIN_PARA>.size)
                chainPara.RequestedUsage.dwType = DWORD(USAGE_MATCH_TYPE_AND)
                chainPara.RequestedUsage.Usage.cUsageIdentifier = 1
                chainPara.RequestedUsage.Usage.rgpszUsageIdentifier = oidPtrPtr

                var chainContext: UnsafePointer<CERT_CHAIN_CONTEXT>? = nil
                let chainFlags = DWORD(CERT_CHAIN_REVOCATION_CHECK_CHAIN_EXCLUDE_ROOT) |
                                 DWORD(CERT_CHAIN_REVOCATION_ACCUMULATIVE_TIMEOUT)
                let built: Bool = CertGetCertificateChain(
                    nil,
                    cert,
                    nil,
                    cert.pointee.hCertStore,
                    &chainPara,
                    chainFlags,
                    nil,
                    &chainContext
                )
                guard built, let chain = chainContext else { return false }
                defer { CertFreeCertificateChain(chain) }

                var hostW: [WCHAR] = Array(host.utf16) + [0]
                return hostW.withUnsafeMutableBufferPointer { hostPtr in
                    var httpsPolicy = HTTPSPolicyCallbackData()
                    httpsPolicy.cbStruct = DWORD(MemoryLayout<HTTPSPolicyCallbackData>.size)
                    httpsPolicy.dwAuthType = DWORD(AUTHTYPE_SERVER)
                    // Zero ignore flags: never bypass untrusted roots, expired certs, bad usage, or hostname mismatch.
                    httpsPolicy.fdwChecks = 0
                    httpsPolicy.pwszServerName = hostPtr.baseAddress

                    return withUnsafeMutablePointer(to: &httpsPolicy) { httpsPtr in
                        var policyPara = CERT_CHAIN_POLICY_PARA()
                        policyPara.cbSize = DWORD(MemoryLayout<CERT_CHAIN_POLICY_PARA>.size)
                        policyPara.dwFlags = 0
                        policyPara.pvExtraPolicyPara = UnsafeMutableRawPointer(httpsPtr)

                        var policyStatus = CERT_CHAIN_POLICY_STATUS()
                        policyStatus.cbSize = DWORD(MemoryLayout<CERT_CHAIN_POLICY_STATUS>.size)

                        let verified: Bool = CertVerifyCertificateChainPolicy(
                            kCertChainPolicySSL,
                            chain,
                            &policyPara,
                            &policyStatus
                        )
                        guard verified else { return false }
                        if policyStatus.dwError == 0 { return true }

                        // Soft-fail ONLY when the revocation server itself is unreachable and every other check
                        // (including SSL hostname matching, EKU, expiry, root trust, and active revocation) passes.
                        if policyStatus.dwError == kCryptERevocationOffline || policyStatus.dwError == kCryptENoRevocationCheck {
                            let trustErrors = chain.pointee.TrustStatus.dwErrorStatus
                            let softMask = kCertTrustRevocationUnknown | kCertTrustIsOfflineRevocation
                            guard (trustErrors & ~softMask) == 0 else { return false }

                            // Re-run SSL chain policy ignoring ONLY unknown/offline revocation status so
                            // hostname matching (pwszServerName with fdwChecks = 0) and all other SSL rules execute.
                            var retryPolicyPara = CERT_CHAIN_POLICY_PARA()
                            retryPolicyPara.cbSize = DWORD(MemoryLayout<CERT_CHAIN_POLICY_PARA>.size)
                            retryPolicyPara.dwFlags = kCertChainPolicyIgnoreAllRevUnknownFlags
                            retryPolicyPara.pvExtraPolicyPara = UnsafeMutableRawPointer(httpsPtr)

                            var retryStatus = CERT_CHAIN_POLICY_STATUS()
                            retryStatus.cbSize = DWORD(MemoryLayout<CERT_CHAIN_POLICY_STATUS>.size)

                            let retryVerified: Bool = CertVerifyCertificateChainPolicy(
                                kCertChainPolicySSL,
                                chain,
                                &retryPolicyPara,
                                &retryStatus
                            )
                            return retryVerified && retryStatus.dwError == 0
                        }
                        return false
                    }
                }
            }
        }
        return trusted ? nil : "the certificate for \(host) isn't trusted by Windows"
    }
}

// MARK: - SecureConnection (Windows WinSock2 + SChannel)

/// Bytes on one connection. The socket starts plain or immediately requests TLS (`tls`), or upgrades via STARTTLS (`startTLS`);
/// nothing may be written in the clear except what the caller marks as the pre-TLS handshake, and only before TLS has been asked for.
final class SecureConnection: @unchecked Sendable {
    let host: String
    let port: Int
    let timeout: TimeInterval
    private static let crlf = Data([13, 10])
    static let writePiece = 64 * 1024

    private let trust: TrustPolicy
    private let connectionDeadline: Date?
    private let ioQueue = DispatchQueue(label: "woozy-mail.imap.windows.io", qos: .userInitiated)
    private let stateLock = NSLock()
    private let wipeLock = NSLock()

    // Protected by `stateLock`.
    private var _tlsRequested = false
    private var _tlsVerified = false
    private var _pendingStartTLSCheck = false
    private var _trustFailure: String?
    private var _closed = false
    private var cancelEvent: HANDLE?

    // Owned exclusively by `ioQueue` (and `deinit` once no `ioQueue` work remains).
    private var sock: SOCKET = kInvalidSocket
    private var socketEvent: WSAEVENT? = nil
    private var credHandle = CredHandle()
    private var hasCred = false
    private var ctxtHandle = CtxtHandle()
    private var hasCtxt = false
    private var streamSizes = SecPkgContext_StreamSizes()
    private var tlsActive = false
    private var encryptedReadBuffer = Data()

    // Plaintext framing state (owned by sequential async caller).
    private var buffer = Data()
    private var readOffset = 0
    /// When the current exchange must be over, however slowly the server dribbles bytes. Nil: only the per-read timeout.
    private var deadline: Date?
    /// A longer wait for each read, for an answer a server may take a while to give (SMTP's reply to the final ".").
    private var readWait: TimeInterval?

    var closed: Bool { stateLock.withLock { _closed } }
    private var tlsRequested: Bool {
        get { stateLock.withLock { _tlsRequested } }
        set { stateLock.withLock { _tlsRequested = newValue } }
    }
    private var trustFailure: String? { stateLock.withLock { _trustFailure } }
    private var available: Int { buffer.count - readOffset }

    /// Opens the connection lazily on first I/O. With `.tls` the TLS handshake runs before any byte is read or written.
    /// `resourceTimeout` defaults to `0` (disabled) for persistent IMAP connections; short-lived SMTP connections pass a finite cap.
    init(host: String, port: Int, security: ServerSecurity, timeout: TimeInterval, trust: TrustPolicy, resourceTimeout: TimeInterval = 0) {
        self.host = host
        self.port = port
        self.timeout = timeout
        self.trust = trust
        self.connectionDeadline = resourceTimeout > 0 ? Date().addingTimeInterval(resourceTimeout) : nil
        self.cancelEvent = CreateEventW(nil, true, false, nil)
        if security == .tls {
            self._tlsRequested = true
        }
    }

    deinit {
        teardownHandlesLocked()
        if let ev = cancelEvent {
            CloseHandle(ev)
            cancelEvent = nil
        }
    }

    /// True once TLS was started and the server's certificate passed the trust check.
    var isSecure: Bool {
        stateLock.withLock { _tlsRequested && _tlsVerified }
    }

    /// Upgrades the connection after the server said yes to STARTTLS. Anything the server sent after that yes and before the
    /// handshake would be plain text a third party could have injected, so it is refused rather than read.
    func upgradeToTLS() throws {
        guard available == 0 else {
            close()
            throw MailError("The mail server sent unexpected data before the secure connection started, so Woozy Mail stopped.")
        }
        stateLock.withLock {
            _tlsRequested = true
            _pendingStartTLSCheck = true
        }
    }

    /// Writes bytes. Refused unless TLS is on, except for the few plain words of the STARTTLS handshake (`beforeTLS`), which
    /// are themselves refused once TLS has been asked for.
    func write(_ data: Data, beforeTLS: Bool = false) async throws {
        guard !closed else { throw MailError("The connection to \(host) is closed.") }
        if beforeTLS {
            guard !tlsRequested else { throw MailError("Woozy Mail refused to send that outside the secure connection.") }
        } else {
            // Once TLS is asked for, nothing goes out until the handshake has finished and the certificate passed.
            guard tlsRequested, trustFailure == nil else {
                throw MailError("The connection to \(host) isn't secure, so nothing was sent.")
            }
        }
        let baseIndex = data.startIndex
        var offset = 0
        repeat {
            let endOffset = min(data.count, offset + Self.writePiece)
            let piece = data.subdata(in: (baseIndex + offset)..<(baseIndex + endOffset))
            let opWait = effectiveWait(base: timeout)
            guard opWait > 0 else {
                close()
                throw MailError("\(host) took too long to answer.", noAnswer: true)
            }
            let opDeadline = Date().addingTimeInterval(opWait)
            try await runIO(wait: opWait) {
                try self.connectIfNeeded(until: opDeadline)
                if !beforeTLS {
                    try self.ensureTLSIfRequested(until: opDeadline)
                }
                if self.tlsActive {
                    try self.sendEncrypted(piece, until: opDeadline)
                } else {
                    try self.rawSendAll(piece, until: opDeadline)
                }
            }
            offset = endOffset
        } while offset < data.count
    }

    private func compactIfNeeded() {
        if readOffset >= buffer.count {
            buffer.removeAll(keepingCapacity: buffer.count <= 65_536)
            readOffset = 0
        } else if readOffset > 4_096 && readOffset * 2 >= buffer.count {
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + readOffset))
            readOffset = 0
        }
    }

    /// One line without its CRLF.
    func readLine(maxLength: Int = 100_000) async throws -> Data {
        var scanOffset = 0
        while true {
            let searchStart = buffer.startIndex + readOffset + scanOffset
            if searchStart < buffer.endIndex,
               let range = buffer.range(of: Self.crlf, in: searchStart..<buffer.endIndex) {
                let lineStart = buffer.startIndex + readOffset
                let line = Data(buffer[lineStart..<range.lowerBound])
                readOffset = range.upperBound - buffer.startIndex
                compactIfNeeded()
                return line
            }
            let currentAvailable = available
            guard currentAvailable <= maxLength else {
                // The stream can't be followed past a line not read: the connection is done with.
                close()
                throw MailError("The mail server sent a line far too long to read.")
            }
            scanOffset = max(0, currentAvailable - 1)
            try await fill()
        }
    }

    /// One line, but when it runs past `maxLength` its start is dropped while reading on to its end (up to `skipLimit`
    /// bytes in all), so the stream stays in step. `truncated` says so; `line` is then only the line's last part, and `skipped`
    /// is how many bytes were dropped.
    func readLine(maxLength: Int, skipLimit: Int) async throws -> (line: Data, truncated: Bool, skipped: Int) {
        var skipper = OverlongLine()
        while true {
            if let got = skipper.take(from: &buffer, offset: &readOffset, maxLength: maxLength) {
                compactIfNeeded()
                return (got.line, got.truncated, skipper.skipped)
            }
            compactIfNeeded()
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
        if count == 0 { return Data() }
        while available < count { try await fill() }
        let start = buffer.startIndex + readOffset
        let out = Data(buffer[start..<(start + count)])
        readOffset += count
        compactIfNeeded()
        return out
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
            if available == 0 { try await fill() }
            let take = min(left, available)
            readOffset += take
            compactIfNeeded()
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
    var hasBufferedBytes: Bool { available > 0 }

    func close() {
        let shouldClose: Bool = stateLock.withLock {
            if _closed { return false }
            _closed = true
            if let ev = cancelEvent { _ = SetEvent(ev) }
            return true
        }
        guard shouldClose else { return }
        ioQueue.async {
            self.teardownHandlesLocked()
        }
    }

    // MARK: - Reading & bounded async bridge

    private func effectiveWait(base: TimeInterval) -> TimeInterval {
        var wait = base
        if let deadline {
            wait = min(wait, deadline.timeIntervalSinceNow)
        }
        if let connectionDeadline {
            wait = min(wait, connectionDeadline.timeIntervalSinceNow)
        }
        return wait
    }

    private func fill() async throws {
        guard !closed else { throw MailError("The connection to \(host) is closed.") }
        let wait = effectiveWait(base: readWait ?? timeout)
        guard wait > 0 else {
            close()
            throw MailError("\(host) took too long to answer.", noAnswer: true)
        }
        let opDeadline = Date().addingTimeInterval(wait)
        let chunk: Data
        do {
            chunk = try await runIO(wait: wait) {
                try self.connectIfNeeded(until: opDeadline)
                try self.ensureTLSIfRequested(until: opDeadline)
                if self.tlsActive {
                    return try self.readDecrypted(until: opDeadline)
                } else {
                    return try self.readPlain(until: opDeadline)
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let deadline, deadline.timeIntervalSinceNow <= 0 {
                close()
                throw MailError("\(host) took too long to answer.", noAnswer: true)
            }
            throw error
        }
        if !chunk.isEmpty {
            buffer.append(chunk)
            return
        }
        close()
        if let reason = trustFailure {
            throw MailError("Couldn't connect securely to \(host): \(reason).")
        }
        throw MailError("\(host) closed the connection.", noAnswer: true)
    }

    private struct Expired: Error {}

    /// Executes blocking WinSock2/SChannel work off the Swift cooperative pool with exact timeout and instant cancellation.
    private func runIO<T: Sendable>(wait: TimeInterval, _ work: @escaping @Sendable () throws -> T) async throws -> T {
        let state = WindowsBoundState<T>()
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                    let workItem = DispatchWorkItem { [weak self] in
                        guard let cont = state.finish() else { return }
                        self?.signalCancel()
                        cont.resume(throwing: Expired())
                    }
                    guard !Task.isCancelled, state.install(continuation, timer: workItem) else {
                        workItem.cancel()
                        self.signalCancel()
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + max(0.05, wait + 0.5), execute: workItem)
                    ioQueue.async {
                        let result: Result<T, Error>
                        do {
                            result = .success(try work())
                        } catch {
                            result = .failure(error)
                        }
                        guard let cont = state.finish() else { return }
                        cont.resume(with: result)
                    }
                }
            } onCancel: { [weak self] in
                if let cont = state.cancel() {
                    self?.signalCancel()
                    cont.resume(throwing: CancellationError())
                } else {
                    self?.signalCancel()
                }
            }
        } catch is Expired {
            close()
            throw MailError("\(host) didn't answer in time.", noAnswer: true)
        } catch is CancellationError {
            close()
            throw CancellationError()
        }
    }

    private func signalCancel() {
        stateLock.withLock {
            if let ev = cancelEvent { _ = SetEvent(ev) }
        }
    }

    // MARK: - WinSock2 transport (runs on `ioQueue` only)

    private func connectIfNeeded(until opDeadline: Date) throws {
        if sock != kInvalidSocket { return }
        guard !closed else { throw MailError("The connection to \(host) is closed.") }
        guard WinSockRuntime.initResult == 0 else {
            throw MailError("Couldn't connect to \(host) on port \(port). Check the server and port.")
        }

        var hints = ADDRINFOA()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP.rawValue

        var addrList: UnsafeMutablePointer<ADDRINFOA>? = nil
        let resolveStatus: Int32 = host.withCString { hostPtr in
            String(port).withCString { portPtr in
                getaddrinfo(hostPtr, portPtr, &hints, &addrList)
            }
        }
        guard resolveStatus == 0, let firstAddr = addrList else {
            throw mapWinsockError(resolveStatus)
        }
        defer { freeaddrinfo(addrList) }

        guard let ev = WSACreateEvent() else {
            throw MailError("Couldn't connect to \(host) on port \(port). Check the server and port.")
        }

        var lastError = Int32(WSAECONNREFUSED)
        var current: UnsafeMutablePointer<ADDRINFOA>? = firstAddr
        while let entry = current {
            current = entry.pointee.ai_next
            if closed {
                WSACloseEvent(ev)
                throw CancellationError()
            }
            let remaining = opDeadline.timeIntervalSinceNow
            guard remaining > 0 else {
                WSACloseEvent(ev)
                throw MailError("\(host) didn't answer in time.", noAnswer: true)
            }
            // If another address record follows (e.g. IPv4 after unreachable IPv6), cap this attempt so fallback gets time.
            let attemptDeadline = current != nil
                ? Date().addingTimeInterval(min(remaining, max(1.5, remaining / 2.0)))
                : opDeadline

            let candidate = socket(entry.pointee.ai_family, entry.pointee.ai_socktype, entry.pointee.ai_protocol)
            if candidate == kInvalidSocket {
                lastError = WSAGetLastError()
                continue
            }

            configureSocketOptions(candidate)

            if WSAEventSelect(candidate, ev, FD_CONNECT | FD_READ | FD_WRITE | FD_CLOSE) == SOCKET_ERROR {
                lastError = WSAGetLastError()
                closesocket(candidate)
                continue
            }

            let rc = connect(candidate, entry.pointee.ai_addr, Int32(entry.pointee.ai_addrlen))
            if rc == 0 {
                sock = candidate
                socketEvent = ev
                return
            }

            let err = WSAGetLastError()
            if err == WSAEWOULDBLOCK || err == WSAEINPROGRESS {
                do {
                    try waitForSocketEvent(socket: candidate, event: ev, until: attemptDeadline, resetEvent: false)
                    var netEvents = WSANETWORKEVENTS()
                    if WSAEnumNetworkEvents(candidate, ev, &netEvents) == 0,
                       (netEvents.lNetworkEvents & FD_CONNECT) != 0 {
                        let connectErr = networkErrorCode(netEvents, bit: Int(FD_CONNECT_BIT))
                        if connectErr == 0 {
                            sock = candidate
                            socketEvent = ev
                            return
                        }
                        lastError = connectErr
                    } else {
                        lastError = WSAGetLastError()
                    }
                } catch is CancellationError {
                    closesocket(candidate)
                    WSACloseEvent(ev)
                    throw CancellationError()
                } catch {
                    lastError = Int32(WSAETIMEDOUT)
                }
            } else {
                lastError = err
            }
            closesocket(candidate)
        }

        WSACloseEvent(ev)
        throw mapWinsockError(lastError)
    }

    private func configureSocketOptions(_ candidate: SOCKET) {
        var noDelay: Int32 = 1
        _ = withUnsafeBytes(of: &noDelay) { raw in
            setsockopt(candidate, IPPROTO_TCP.rawValue, TCP_NODELAY, raw.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(raw.count))
        }
        var timeoutMs = DWORD(max(1_000, min(Int(timeout * 1_000), Int(Int32.max))))
        _ = withUnsafeBytes(of: &timeoutMs) { raw in
            let ptr = raw.baseAddress?.assumingMemoryBound(to: CChar.self)
            _ = setsockopt(candidate, SOL_SOCKET, SO_RCVTIMEO, ptr, Int32(raw.count))
            _ = setsockopt(candidate, SOL_SOCKET, SO_SNDTIMEO, ptr, Int32(raw.count))
        }
    }

    private func networkErrorCode(_ events: WSANETWORKEVENTS, bit: Int) -> Int32 {
        var copy = events.iErrorCode
        return withUnsafeBytes(of: &copy) { raw in
            let ints = raw.bindMemory(to: Int32.self)
            guard bit >= 0 && bit < ints.count else { return 0 }
            return ints[bit]
        }
    }

    private func waitForSocketEvent(socket: SOCKET, event: WSAEVENT, until opDeadline: Date, resetEvent: Bool = true) throws {
        guard !closed else { throw CancellationError() }
        let remainingSec = opDeadline.timeIntervalSinceNow
        guard remainingSec > 0 else {
            throw MailError("\(host) didn't answer in time.", noAnswer: true)
        }
        let waitMs = DWORD(max(1, min(Int((remainingSec * 1_000.0).rounded(.up)), Int(Int32.max))))
        let cancel: HANDLE? = stateLock.withLock { cancelEvent }
        var handles: [WSAEVENT?] = cancel != nil ? [event, cancel] : [event]
        let result: DWORD = handles.withUnsafeBufferPointer { buf in
            WSAWaitForMultipleEvents(DWORD(buf.count), buf.baseAddress, false, waitMs, false)
        }
        if result == DWORD(WSA_WAIT_EVENT_0) {
            if resetEvent { _ = WSAResetEvent(event) }
            return
        }
        if cancel != nil && result == DWORD(WSA_WAIT_EVENT_0 + 1) {
            throw CancellationError()
        }
        if result == DWORD(WSA_WAIT_TIMEOUT) {
            throw MailError("\(host) didn't answer in time.", noAnswer: true)
        }
        throw mapWinsockError(WSAGetLastError())
    }

    private func rawSendAll(_ data: Data, until opDeadline: Date) throws {
        guard !data.isEmpty else { return }
        guard sock != kInvalidSocket, let ev = socketEvent else {
            throw MailError("The connection to \(host) is closed.")
        }
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return }
            var sentTotal = 0
            while sentTotal < raw.count {
                if closed { throw CancellationError() }
                let remaining = raw.count - sentTotal
                let n = send(sock, base.advanced(by: sentTotal), Int32(min(remaining, 64 * 1024)), 0)
                if n > 0 {
                    sentTotal += Int(n)
                    continue
                }
                if n == 0 {
                    teardownHandlesLocked()
                    throw MailError("\(host) closed the connection.", noAnswer: true)
                }
                let err = WSAGetLastError()
                if err == WSAEWOULDBLOCK || err == WSAEINTR {
                    try waitForSocketEvent(socket: sock, event: ev, until: opDeadline)
                    continue
                }
                teardownHandlesLocked()
                throw mapWinsockError(err)
            }
        }
    }

    private func rawRecv(maxLength: Int, until opDeadline: Date) throws -> Data {
        guard sock != kInvalidSocket, let ev = socketEvent else {
            throw MailError("The connection to \(host) is closed.")
        }
        var buf = [UInt8](repeating: 0, count: maxLength)
        while true {
            if closed { throw CancellationError() }
            let n: Int32 = buf.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return -1 }
                return recv(sock, base, Int32(maxLength), 0)
            }
            if n > 0 {
                return Data(buf.prefix(Int(n)))
            }
            if n == 0 {
                return Data()
            }
            let err = WSAGetLastError()
            if err == WSAEWOULDBLOCK || err == WSAEINTR {
                try waitForSocketEvent(socket: sock, event: ev, until: opDeadline)
                continue
            }
            teardownHandlesLocked()
            throw mapWinsockError(err)
        }
    }

    private func readPlain(until opDeadline: Date) throws -> Data {
        try rawRecv(maxLength: 65_536, until: opDeadline)
    }

    // MARK: - SChannel TLS 1.2+ handshake & verification (runs on `ioQueue` only)

    private func ensureTLSIfRequested(until opDeadline: Date) throws {
        guard tlsRequested else { return }
        if tlsActive { return }
        if let reason = trustFailure {
            throw MailError("Couldn't connect securely to \(host): \(reason).")
        }

        // Strict STARTTLS check: refuse if unsolicited plaintext bytes already arrived in the kernel socket buffer.
        let needPeek: Bool = stateLock.withLock {
            let pending = _pendingStartTLSCheck
            _pendingStartTLSCheck = false
            return pending
        }
        if needPeek, sock != kInvalidSocket {
            var probe: UInt8 = 0
            let peeked: Int32 = withUnsafeMutablePointer(to: &probe) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: 1) { cPtr in
                    recv(sock, cPtr, 1, MSG_PEEK)
                }
            }
            if peeked > 0 {
                teardownHandlesLocked()
                throw MailError("The mail server sent unexpected data before the secure connection started, so Woozy Mail stopped.")
            }
            if peeked == 0 {
                teardownHandlesLocked()
                throw MailError("\(host) closed the connection.", noAnswer: true)
            }
            let peekErr = WSAGetLastError()
            if peekErr != WSAEWOULDBLOCK && peekErr != WSAEINTR {
                teardownHandlesLocked()
                throw mapWinsockError(peekErr)
            }
        }

        try acquireCredentials()
        try performInitialHandshake(until: opDeadline)
        try verifyProtocolAndCertificate()
        try queryStreamSizes()
        tlsActive = true
        stateLock.withLock { _tlsVerified = true }
    }

    private func acquireCredentials() throws {
        if hasCred { return }
        var expiry = TimeStamp()
        var pkg = kSchannelPackageName

        // Prefer SCH_CREDENTIALS (v5) disabling everything older than TLS 1.2 so both TLS 1.2 and TLS 1.3 work.
        var tlsParams = TLS_PARAMETERS()
        tlsParams.grbitDisabledProtocols = kSPProtSSL2Client | kSPProtSSL3Client | kSPProtTLS10Client | kSPProtTLS11Client
        var status: SECURITY_STATUS = withUnsafeMutablePointer(to: &tlsParams) { paramsPtr in
            var schCred = SCH_CREDENTIALS()
            schCred.dwVersion = DWORD(SCH_CREDENTIALS_VERSION)
            schCred.dwFlags = DWORD(SCH_CRED_NO_DEFAULT_CREDS) |
                              DWORD(SCH_CRED_MANUAL_CRED_VALIDATION) |
                              DWORD(SCH_USE_STRONG_CRYPTO)
            schCred.cTlsParameters = 1
            schCred.pTlsParameters = paramsPtr
            return pkg.withUnsafeMutableBufferPointer { pkgPtr in
                AcquireCredentialsHandleW(
                    nil,
                    pkgPtr.baseAddress,
                    DWORD(SECPKG_CRED_OUTBOUND),
                    nil,
                    &schCred,
                    nil,
                    nil,
                    &credHandle,
                    &expiry
                )
            }
        }

        // Fallback to legacy SCHANNEL_CRED (v4) on older Windows 10 builds.
        if status == kSecEInvalidToken || status == kSecEUnsupportedFunction {
            for protocols in [kSPProtTLS12Client | kSPProtTLS13Client, kSPProtTLS12Client] {
                var legacy = SCHANNEL_CRED()
                legacy.dwVersion = DWORD(SCHANNEL_CRED_VERSION)
                legacy.grbitEnabledProtocols = protocols
                legacy.dwFlags = DWORD(SCH_CRED_NO_DEFAULT_CREDS) |
                                 DWORD(SCH_CRED_MANUAL_CRED_VALIDATION) |
                                 DWORD(SCH_USE_STRONG_CRYPTO)
                status = pkg.withUnsafeMutableBufferPointer { pkgPtr in
                    AcquireCredentialsHandleW(
                        nil,
                        pkgPtr.baseAddress,
                        DWORD(SECPKG_CRED_OUTBOUND),
                        nil,
                        &legacy,
                        nil,
                        nil,
                        &credHandle,
                        &expiry
                    )
                }
                if status == kSecEOK { break }
            }
        }

        guard status == kSecEOK else {
            teardownHandlesLocked()
            throw MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
        }
        hasCred = true
    }

    private func performInitialHandshake(until opDeadline: Date) throws {
        var targetW: [WCHAR] = Array(host.utf16) + [0]
        var outBuf = SecBuffer(cbBuffer: 0, BufferType: ULONG(SECBUFFER_TOKEN), pvBuffer: nil)
        var outAttrs: ULONG = 0

        let initialStatus: SECURITY_STATUS = targetW.withUnsafeMutableBufferPointer { targetPtr in
            withUnsafeMutablePointer(to: &outBuf) { outPtr in
                var outDesc = SecBufferDesc(ulVersion: ULONG(SECBUFFER_VERSION), cBuffers: 1, pBuffers: outPtr)
                return InitializeSecurityContextW(
                    &credHandle,
                    nil,
                    targetPtr.baseAddress,
                    kISCReqFlags,
                    0,
                    ULONG(SECURITY_NATIVE_DREP),
                    nil,
                    0,
                    &ctxtHandle,
                    &outDesc,
                    &outAttrs,
                    nil
                )
            }
        }
        defer {
            if let p = outBuf.pvBuffer { _ = FreeContextBuffer(p) }
        }
        guard initialStatus == kSecIContinueNeeded else {
            teardownHandlesLocked()
            throw MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
        }
        hasCtxt = true

        if outBuf.cbBuffer > 0, let ptr = outBuf.pvBuffer {
            let clientHello = Data(bytes: ptr, count: Int(outBuf.cbBuffer))
            try rawSendAll(clientHello, until: opDeadline)
        }

        try continueHandshakeLoop(until: opDeadline, readFirstIfEmpty: true)
    }

    private func continueHandshakeLoop(until opDeadline: Date, readFirstIfEmpty: Bool) throws {
        var targetW: [WCHAR] = Array(host.utf16) + [0]
        var status: SECURITY_STATUS = kSecIContinueNeeded
        var shouldReadIfEmpty = readFirstIfEmpty

        while status == kSecIContinueNeeded || status == kSecEIncompleteMessage {
            if status == kSecEIncompleteMessage || (shouldReadIfEmpty && encryptedReadBuffer.isEmpty) {
                guard encryptedReadBuffer.count < kMaxHandshakeBufferBytes else {
                    teardownHandlesLocked()
                    throw MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
                }
                let maxChunk = min(16 * 1024, kMaxHandshakeBufferBytes - encryptedReadBuffer.count)
                let received = try rawRecv(maxLength: maxChunk, until: opDeadline)
                guard !received.isEmpty else {
                    teardownHandlesLocked()
                    throw MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
                }
                encryptedReadBuffer.append(received)
            }
            shouldReadIfEmpty = true

            var outBuffers: [SecBuffer] = [
                SecBuffer(cbBuffer: 0, BufferType: ULONG(SECBUFFER_TOKEN), pvBuffer: nil),
                SecBuffer(cbBuffer: 0, BufferType: ULONG(SECBUFFER_ALERT), pvBuffer: nil),
            ]
            var outAttrs: ULONG = 0

            let (stepStatus, extraCount): (SECURITY_STATUS, Int?) = encryptedReadBuffer.withUnsafeMutableBytes { raw in
                var inBuffers: [SecBuffer] = [
                    SecBuffer(cbBuffer: ULONG(raw.count), BufferType: ULONG(SECBUFFER_TOKEN), pvBuffer: raw.baseAddress),
                    SecBuffer(cbBuffer: 0, BufferType: ULONG(SECBUFFER_EMPTY), pvBuffer: nil),
                ]
                let st: SECURITY_STATUS = targetW.withUnsafeMutableBufferPointer { targetPtr in
                    inBuffers.withUnsafeMutableBufferPointer { inPtr in
                        outBuffers.withUnsafeMutableBufferPointer { outPtr in
                            var inDesc = SecBufferDesc(ulVersion: ULONG(SECBUFFER_VERSION), cBuffers: 2, pBuffers: inPtr.baseAddress)
                            var outDesc = SecBufferDesc(ulVersion: ULONG(SECBUFFER_VERSION), cBuffers: 2, pBuffers: outPtr.baseAddress)
                            return InitializeSecurityContextW(
                                &credHandle,
                                &ctxtHandle,
                                targetPtr.baseAddress,
                                kISCReqFlags,
                                0,
                                ULONG(SECURITY_NATIVE_DREP),
                                &inDesc,
                                0,
                                nil,
                                &outDesc,
                                &outAttrs,
                                nil
                            )
                        }
                    }
                }
                let extra: Int? = (inBuffers[1].BufferType == ULONG(SECBUFFER_EXTRA) && inBuffers[1].cbBuffer > 0)
                    ? Int(inBuffers[1].cbBuffer)
                    : nil
                return (st, extra)
            }

            defer {
                for b in outBuffers {
                    if let p = b.pvBuffer { _ = FreeContextBuffer(p) }
                }
            }

            status = stepStatus

            // Transmit handshake response token (or fatal alert token when ISC_RET_EXTENDED_ERROR is set).
            if status == kSecEOK || status == kSecIContinueNeeded || (status < 0 && (outAttrs & kISCRetExtendedError) != 0) {
                if outBuffers[0].cbBuffer > 0, let ptr = outBuffers[0].pvBuffer {
                    let token = Data(bytes: ptr, count: Int(outBuffers[0].cbBuffer))
                    if status < 0 {
                        try? rawSendAll(token, until: opDeadline)
                    } else {
                        try rawSendAll(token, until: opDeadline)
                    }
                }
            }

            // Preserve SECBUFFER_EXTRA: mail servers frequently coalesce encrypted greetings with TLS Finished.
            if status == kSecEIncompleteMessage {
                continue
            } else if let extraCount, extraCount > 0, extraCount <= encryptedReadBuffer.count {
                encryptedReadBuffer = Data(encryptedReadBuffer.suffix(extraCount))
            } else {
                encryptedReadBuffer.removeAll(keepingCapacity: true)
            }

            if status == kSecEOK {
                return
            }
            if status != kSecIContinueNeeded {
                teardownHandlesLocked()
                throw MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
            }
        }
    }

    private func verifyProtocolAndCertificate() throws {
        // Belt-and-suspenders floor check: refuse TLS 1.1 and older even if host registry keys are weakened.
        var connInfo = SecPkgContext_ConnectionInfo()
        let ciStatus = QueryContextAttributesW(&ctxtHandle, ULONG(SECPKG_ATTR_CONNECTION_INFO), &connInfo)
        let allowedProtocols = kSPProtTLS12Client | kSPProtTLS13Client
        guard ciStatus == kSecEOK, (connInfo.dwProtocol & allowedProtocols) != 0 else {
            teardownHandlesLocked()
            throw MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
        }

        // Validate remote certificate chain + SNI hostname against Windows system trust store (no "accept anyway").
        var certContext: UnsafePointer<CERT_CONTEXT>? = nil
        let certStatus = QueryContextAttributesW(&ctxtHandle, ULONG(SECPKG_ATTR_REMOTE_CERT_CONTEXT), &certContext)
        guard certStatus == kSecEOK, let cert = certContext else {
            teardownHandlesLocked()
            throw MailError("Couldn't connect securely to \(host): the server didn't present a certificate.")
        }
        defer { _ = CertFreeCertificateContext(cert) }

        if let reason = trust.evaluate(cert, host) {
            stateLock.withLock {
                _trustFailure = reason
                _tlsVerified = false
            }
            teardownHandlesLocked()
            throw MailError("Couldn't connect securely to \(host): \(reason).")
        }
    }

    private func queryStreamSizes() throws {
        var sizes = SecPkgContext_StreamSizes()
        let status = QueryContextAttributesW(&ctxtHandle, ULONG(SECPKG_ATTR_STREAM_SIZES), &sizes)
        guard status == kSecEOK, sizes.cbMaximumMessage > 0 else {
            teardownHandlesLocked()
            throw MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
        }
        streamSizes = sizes
    }

    // MARK: - SChannel EncryptMessage / DecryptMessage (runs on `ioQueue` only)

    private func sendEncrypted(_ data: Data, until opDeadline: Date) throws {
        guard !data.isEmpty else { return }
        let headerLen = Int(streamSizes.cbHeader)
        let trailerLen = Int(streamSizes.cbTrailer)
        let maxChunk = max(1, min(Int(streamSizes.cbMaximumMessage), Self.writePiece))

        let baseIndex = data.startIndex
        var offset = 0
        while offset < data.count {
            let chunkLen = min(maxChunk, data.count - offset)
            var frame = [UInt8](repeating: 0, count: headerLen + chunkLen + trailerLen)
            defer { wipeFrame(&frame) }

            frame.withUnsafeMutableBufferPointer { frameBuf in
                guard let dst = frameBuf.baseAddress else { return }
                let range = (baseIndex + offset)..<(baseIndex + offset + chunkLen)
                data.copyBytes(to: dst.advanced(by: headerLen), from: range)
            }

            let (status, wireLen): (SECURITY_STATUS, Int) = frame.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return (kSecEInvalidToken, 0) }
                var bufs: [SecBuffer] = [
                    SecBuffer(cbBuffer: ULONG(headerLen), BufferType: ULONG(SECBUFFER_STREAM_HEADER), pvBuffer: base),
                    SecBuffer(cbBuffer: ULONG(chunkLen), BufferType: ULONG(SECBUFFER_DATA), pvBuffer: base.advanced(by: headerLen)),
                    SecBuffer(cbBuffer: ULONG(trailerLen), BufferType: ULONG(SECBUFFER_STREAM_TRAILER), pvBuffer: base.advanced(by: headerLen + chunkLen)),
                    SecBuffer(cbBuffer: 0, BufferType: ULONG(SECBUFFER_EMPTY), pvBuffer: nil),
                ]
                let st: SECURITY_STATUS = bufs.withUnsafeMutableBufferPointer { bufPtr in
                    var desc = SecBufferDesc(ulVersion: ULONG(SECBUFFER_VERSION), cBuffers: 4, pBuffers: bufPtr.baseAddress)
                    return EncryptMessage(&ctxtHandle, 0, &desc, 0)
                }
                let total = Int(bufs[0].cbBuffer) + Int(bufs[1].cbBuffer) + Int(bufs[2].cbBuffer)
                return (st, total)
            }
            guard status == kSecEOK, wireLen > 0, wireLen <= frame.count else {
                teardownHandlesLocked()
                throw MailError("Lost the connection to \(host).", noAnswer: true)
            }
            try rawSendAll(Data(frame.prefix(wireLen)), until: opDeadline)
            offset += chunkLen
        }
    }

    private func readDecrypted(until opDeadline: Date) throws -> Data {
        var needMoreData = encryptedReadBuffer.isEmpty

        while true {
            if needMoreData {
                guard encryptedReadBuffer.count < kMaxEncryptedRecordBytes else {
                    teardownHandlesLocked()
                    throw MailError("Lost the connection to \(host).", noAnswer: true)
                }
                let maxChunk = min(16 * 1024, kMaxEncryptedRecordBytes - encryptedReadBuffer.count)
                let received = try rawRecv(maxLength: maxChunk, until: opDeadline)
                if received.isEmpty {
                    // Clean EOF with no partial record, or premature close mid-record: return empty so `fill()` reports closed.
                    return Data()
                }
                encryptedReadBuffer.append(received)
                needMoreData = false
            }

            let (status, plain, trailing): (SECURITY_STATUS, Data, Data) = encryptedReadBuffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return (kSecEIncompleteMessage, Data(), Data()) }
                var bufs: [SecBuffer] = [
                    SecBuffer(cbBuffer: ULONG(raw.count), BufferType: ULONG(SECBUFFER_DATA), pvBuffer: base),
                    SecBuffer(cbBuffer: 0, BufferType: ULONG(SECBUFFER_EMPTY), pvBuffer: nil),
                    SecBuffer(cbBuffer: 0, BufferType: ULONG(SECBUFFER_EMPTY), pvBuffer: nil),
                    SecBuffer(cbBuffer: 0, BufferType: ULONG(SECBUFFER_EMPTY), pvBuffer: nil),
                ]
                let st: SECURITY_STATUS = bufs.withUnsafeMutableBufferPointer { bufPtr in
                    var desc = SecBufferDesc(ulVersion: ULONG(SECBUFFER_VERSION), cBuffers: 4, pBuffers: bufPtr.baseAddress)
                    return DecryptMessage(&ctxtHandle, &desc, 0, nil)
                }
                var outPlain = Data()
                var outExtra = Data()
                for b in bufs {
                    if b.BufferType == ULONG(SECBUFFER_DATA), b.cbBuffer > 0, let p = b.pvBuffer {
                        outPlain.append(p.assumingMemoryBound(to: UInt8.self), count: Int(b.cbBuffer))
                    } else if b.BufferType == ULONG(SECBUFFER_EXTRA), b.cbBuffer > 0, let p = b.pvBuffer {
                        outExtra.append(p.assumingMemoryBound(to: UInt8.self), count: Int(b.cbBuffer))
                    }
                }
                return (st, outPlain, outExtra)
            }

            switch status {
            case kSecEOK:
                encryptedReadBuffer = trailing
                if !plain.isEmpty { return plain }
                // Valid zero-length TLS record: continue reading instead of signalling EOF.
                needMoreData = encryptedReadBuffer.isEmpty

            case kSecEIncompleteMessage:
                needMoreData = true

            case kSecIContextExpired:
                encryptedReadBuffer.removeAll(keepingCapacity: false)
                teardownHandlesLocked()
                return Data()

            case kSecIRenegotiate:
                // Required for TLS 1.3 post-handshake messages (NewSessionTicket / KeyUpdate) on Windows SChannel.
                encryptedReadBuffer = trailing
                try continueHandshakeLoop(until: opDeadline, readFirstIfEmpty: false)
                try verifyProtocolAndCertificate()
                try queryStreamSizes()
                if !plain.isEmpty { return plain }
                needMoreData = encryptedReadBuffer.isEmpty

            default:
                teardownHandlesLocked()
                throw MailError("Lost the connection to \(host).", noAnswer: true)
            }
        }
    }

    // MARK: - Shutdown & error mapping

    private func sendBestEffortCloseNotify() {
        guard tlsActive, hasCtxt, hasCred, sock != kInvalidSocket else { return }
        var token = kSchannelShutdownToken
        let applied: SECURITY_STATUS = withUnsafeMutableBytes(of: &token) { raw in
            var buf = SecBuffer(cbBuffer: ULONG(raw.count), BufferType: ULONG(SECBUFFER_TOKEN), pvBuffer: raw.baseAddress)
            return withUnsafeMutablePointer(to: &buf) { bufPtr in
                var desc = SecBufferDesc(ulVersion: ULONG(SECBUFFER_VERSION), cBuffers: 1, pBuffers: bufPtr)
                return ApplyControlToken(&ctxtHandle, &desc)
            }
        }
        guard applied == kSecEOK else { return }
        var outBuf = SecBuffer(cbBuffer: 0, BufferType: ULONG(SECBUFFER_TOKEN), pvBuffer: nil)
        var outAttrs: ULONG = 0
        var targetW: [WCHAR] = Array(host.utf16) + [0]
        let status: SECURITY_STATUS = targetW.withUnsafeMutableBufferPointer { targetPtr in
            withUnsafeMutablePointer(to: &outBuf) { outPtr in
                var outDesc = SecBufferDesc(ulVersion: ULONG(SECBUFFER_VERSION), cBuffers: 1, pBuffers: outPtr)
                return InitializeSecurityContextW(
                    &credHandle,
                    &ctxtHandle,
                    targetPtr.baseAddress,
                    kISCReqFlags,
                    0,
                    ULONG(SECURITY_NATIVE_DREP),
                    nil,
                    0,
                    nil,
                    &outDesc,
                    &outAttrs,
                    nil
                )
            }
        }
        defer {
            if let p = outBuf.pvBuffer { _ = FreeContextBuffer(p) }
        }
        if (status == kSecEOK || status == kSecIContinueNeeded), outBuf.cbBuffer > 0, let p = outBuf.pvBuffer {
            _ = send(sock, p.assumingMemoryBound(to: CChar.self), Int32(outBuf.cbBuffer), 0)
        }
    }

    private func teardownHandlesLocked() {
        sendBestEffortCloseNotify()
        tlsActive = false
        encryptedReadBuffer.removeAll(keepingCapacity: false)
        if hasCtxt {
            _ = DeleteSecurityContext(&ctxtHandle)
            hasCtxt = false
        }
        if hasCred {
            _ = FreeCredentialsHandle(&credHandle)
            hasCred = false
        }
        if sock != kInvalidSocket {
            _ = closesocket(sock)
            sock = kInvalidSocket
        }
        if let ev = socketEvent {
            _ = WSACloseEvent(ev)
            socketEvent = nil
        }
    }

    @inline(never)
    private func wipeFrame(_ bytes: inout [UInt8]) {
        guard !bytes.isEmpty else { return }
        bytes.withUnsafeMutableBytes { raw in
            _ = raw.initializeMemory(as: UInt8.self, repeating: 0)
            wipeLock.withLock { _ = raw.baseAddress }
        }
    }

    private func mapWinsockError(_ code: Int32) -> MailError {
        if let reason = trustFailure {
            return MailError("Couldn't connect securely to \(host): \(reason).")
        }
        switch code {
        case Int32(WSAHOST_NOT_FOUND), Int32(WSANO_DATA):
            return MailError("Couldn't find the mail server \(host). Check its name.")
        case Int32(WSAECONNREFUSED), Int32(WSAENETUNREACH), Int32(WSAEHOSTUNREACH):
            return MailError("Couldn't connect to \(host) on port \(port). Check the server and port.")
        case Int32(WSAETIMEDOUT):
            return MailError("\(host) didn't answer in time.", noAnswer: true)
        case Int32(WSAECONNRESET), Int32(WSAECONNABORTED), Int32(WSAENETRESET):
            return MailError("Lost the connection to \(host). Check the internet connection.", noAnswer: true)
        default:
            if tlsRequested && !isSecure {
                return MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
            }
            return MailError("Lost the connection to \(host).", noAnswer: true)
        }
    }
}

/// Synchronises a single Windows I/O continuation with its cancellable watchdog timer and task cancellation handler.
private final class WindowsBoundState<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var timer: DispatchWorkItem?
    private var cancelled = false

    func install(_ continuation: CheckedContinuation<T, Error>, timer: DispatchWorkItem) -> Bool {
        lock.withLock {
            if cancelled { return false }
            self.continuation = continuation
            self.timer = timer
            return true
        }
    }

    func finish() -> CheckedContinuation<T, Error>? {
        let (cont, work) = lock.withLock { () -> (CheckedContinuation<T, Error>?, DispatchWorkItem?) in
            let c = continuation
            let w = timer
            continuation = nil
            timer = nil
            return (c, w)
        }
        work?.cancel()
        return cont
    }

    func cancel() -> CheckedContinuation<T, Error>? {
        let (cont, work) = lock.withLock { () -> (CheckedContinuation<T, Error>?, DispatchWorkItem?) in
            cancelled = true
            let c = continuation
            let w = timer
            continuation = nil
            timer = nil
            return (c, w)
        }
        work?.cancel()
        return cont
    }
}
#endif
