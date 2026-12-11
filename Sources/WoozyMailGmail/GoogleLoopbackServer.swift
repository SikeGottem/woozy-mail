// Ephemeral RFC 8252 loopback HTTP callback server (127.0.0.1:<random-port>/callback) backed by POSIX sockets on macOS/Linux and WinSock2 on Windows for one-click "Continue with Google" OAuth.
import Dispatch
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#elseif os(Windows)
import CWinSecurity
import WinSDK
#elseif canImport(Glibc)
import Glibc
#endif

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

#if os(Windows)
private let kInvalidSocket: SOCKET = ~SOCKET(0)
private let kFionbio: Int32 = Int32(bitPattern: 0x8004_667E) // _IOW('f', 126, u_long)
private let kWinShutdownBoth: Int32 = 2                      // SD_BOTH
private let kWSAInfinite: DWORD = 0xFFFF_FFFF                // WSA_INFINITE

/// Owns the WinSock2 listener socket, event handles, and balanced WSAStartup/WSACleanup lifecycle.
/// Listener resources are closed promptly via `closeListener()` when the accept loop exits, while
/// `WSACleanup()` runs in `deinit` once both the accept loop and all concurrent client workers release `handles`.
private final class WinSockServerHandles: @unchecked Sendable {
    private let lock = NSLock()
    let listenSocket: SOCKET
    let acceptEvent: WOOZY_WSAEVENT
    let stopEvent: WOOZY_WSAEVENT
    private var listenerClosed = false

    init(listenSocket: SOCKET, acceptEvent: WOOZY_WSAEVENT, stopEvent: WOOZY_WSAEVENT) {
        self.listenSocket = listenSocket
        self.acceptEvent = acceptEvent
        self.stopEvent = stopEvent
    }

    deinit {
        closeListener()
        _ = WSACleanup()
    }

    func signalStop() {
        lock.withLock {
            guard !listenerClosed else { return }
            _ = WSASetEvent(stopEvent)
        }
    }

    func closeListener() {
        lock.withLock {
            guard !listenerClosed else { return }
            listenerClosed = true
            _ = WSAEventSelect(listenSocket, nil, 0)
            _ = closesocket(listenSocket)
            _ = WSACloseEvent(acceptEvent)
            _ = WSACloseEvent(stopEvent)
        }
    }
}
#endif

/// Starts a single-use TCP listener bound strictly to IPv4 loopback (127.0.0.1) on an ephemeral OS-assigned port.
public final class GoogleLoopbackServer: GoogleCallbackSession, @unchecked Sendable {
    /// IPv4 loopback 127.0.0.1 in host byte order.
    static let loopbackIPv4HostOrder: UInt32 = 0x7F00_0001

    public let port: UInt16
    public var redirectURI: String { "http://127.0.0.1:\(port)/callback" }

    #if os(Windows)
    private let handles: WinSockServerHandles
    #else
    private let listenFD: Int32
    private let source: DispatchSourceRead
    #endif
    private let queue = DispatchQueue(label: "com.woozy.mail.google-oauth-loopback")
    private let clientQueue = DispatchQueue(label: "com.woozy.mail.google-oauth-loopback.client", attributes: .concurrent)
    private let lock = NSLock()
    private static let maxConcurrentClients = 8
    private var activeClients = 0
    private var expectedState: String?
    private var continuation: CheckedContinuation<GoogleOAuthCallback, Error>?
    private var bufferedResult: Result<GoogleOAuthCallback, Error>?
    private var stopped = false

    private var isStopped: Bool { lock.withLock { stopped } }
    var hasExpectedState: Bool { lock.withLock { expectedState != nil } }

    private func acquireClientSlot() -> Bool {
        lock.withLock {
            guard !stopped, activeClients < Self.maxConcurrentClients else { return false }
            activeClients += 1
            return true
        }
    }

    private func releaseClientSlot() {
        lock.withLock {
            if activeClients > 0 { activeClients -= 1 }
        }
    }

    #if os(Windows)
    private init(handles: WinSockServerHandles, port: UInt16, expectedState: String?) {
        self.handles = handles
        self.port = port
        self.expectedState = expectedState
        self.queue.async { [weak self] in
            Self.runWinSockAcceptLoop(handles: handles) { self }
        }
    }
    #else
    private init(fd: Int32, port: UInt16, expectedState: String?) {
        self.listenFD = fd
        self.port = port
        self.expectedState = expectedState
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        self.source = source
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
        source.setCancelHandler {
            #if canImport(Darwin)
            Darwin.close(fd)
            #elseif canImport(Glibc)
            Glibc.close(fd)
            #endif
        }
        source.resume()
    }
    #endif

    deinit {
        cancel()
    }

    /// Binds to 127.0.0.1 on an available ephemeral port chosen by the operating system.
    /// Pass `expectedState` up front so any stray callback arriving before `waitForCallback` is validated immediately.
    public static func start(expectedState: String? = nil) async throws -> GoogleLoopbackServer {
        #if os(Windows)
        return try startWindows(expectedState: expectedState)
        #else
        return try startPOSIX(expectedState: expectedState)
        #endif
    }

    #if os(Windows)
    private static func startWindows(expectedState: String?) throws -> GoogleLoopbackServer {
        var wsaData = WSADATA()
        let wsaStatus = WSAStartup(WORD(0x0202), &wsaData)
        guard wsaStatus == 0 else {
            throw GoogleAuthError.loopbackFailed("WSAStartup failed (WSA error \(wsaStatus))")
        }
        var cleanupWSAOnError = true
        defer { if cleanupWSAOnError { _ = WSACleanup() } }

        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock != kInvalidSocket else {
            throw GoogleAuthError.loopbackFailed(Self.wsaErrorMessage("socket"))
        }
        var closeSocketOnError = true
        defer { if closeSocketOnError { _ = closesocket(sock) } }

        var one: Int32 = 1
        _ = withUnsafeBytes(of: &one) { raw in
            setsockopt(sock, SOL_SOCKET, woozy_so_exclusiveaddruse(), raw.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(raw.count))
        }

        var addr = SOCKADDR_IN()
        addr.sin_family = ADDRESS_FAMILY(AF_INET)
        addr.sin_port = htons(0)
        addr.sin_addr.S_un.S_addr = htonl(loopbackIPv4HostOrder)

        let bindResult: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: SOCKADDR.self, capacity: 1) { sockPtr in
                bind(sock, sockPtr, Int32(MemoryLayout<SOCKADDR_IN>.size))
            }
        }
        guard bindResult != SOCKET_ERROR else {
            throw GoogleAuthError.loopbackFailed(Self.wsaErrorMessage("bind"))
        }

        guard listen(sock, 8) != SOCKET_ERROR else {
            throw GoogleAuthError.loopbackFailed(Self.wsaErrorMessage("listen"))
        }

        var bound = SOCKADDR_IN()
        var boundLen = Int32(MemoryLayout<SOCKADDR_IN>.size)
        let nameResult: Int32 = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: SOCKADDR.self, capacity: 1) { sockPtr in
                getsockname(sock, sockPtr, &boundLen)
            }
        }
        guard nameResult != SOCKET_ERROR else {
            throw GoogleAuthError.loopbackFailed(Self.wsaErrorMessage("getsockname"))
        }

        let assignedPort = ntohs(bound.sin_port)
        guard assignedPort > 0 else {
            throw GoogleAuthError.loopbackFailed("Windows didn't assign a local callback port.")
        }

        guard let acceptEvent = WSACreateEvent() else {
            throw GoogleAuthError.loopbackFailed(Self.wsaErrorMessage("WSACreateEvent"))
        }
        var closeAcceptOnError = true
        defer { if closeAcceptOnError { _ = WSACloseEvent(acceptEvent) } }

        guard let stopEvent = WSACreateEvent() else {
            throw GoogleAuthError.loopbackFailed(Self.wsaErrorMessage("WSACreateEvent"))
        }
        var closeStopOnError = true
        defer { if closeStopOnError { _ = WSACloseEvent(stopEvent) } }

        guard WSAEventSelect(sock, acceptEvent, FD_ACCEPT) != SOCKET_ERROR else {
            throw GoogleAuthError.loopbackFailed(Self.wsaErrorMessage("WSAEventSelect"))
        }

        let handles = WinSockServerHandles(listenSocket: sock, acceptEvent: acceptEvent, stopEvent: stopEvent)
        closeStopOnError = false
        closeAcceptOnError = false
        closeSocketOnError = false
        cleanupWSAOnError = false
        return GoogleLoopbackServer(handles: handles, port: assignedPort, expectedState: expectedState)
    }

    private static func runWinSockAcceptLoop(handles: WinSockServerHandles, getServer: @escaping () -> GoogleLoopbackServer?) {
        defer { handles.closeListener() }
        let waitEvent0 = woozy_wsa_wait_event_0()
        var events: [WOOZY_WSAEVENT?] = [handles.acceptEvent, handles.stopEvent]
        while true {
            // Do not retain a strong reference to `GoogleLoopbackServer` across the blocking WSAWaitForMultipleEvents call,
            // so dropping the last external reference allows `deinit` -> `cancel()` -> `signalStop()` to run cleanly.
            let alive: Bool = { getServer().map { !$0.isStopped } ?? false }()
            guard alive else { return }
            let waitResult: DWORD = events.withUnsafeBufferPointer { buf in
                WSAWaitForMultipleEvents(DWORD(buf.count), buf.baseAddress, false, kWSAInfinite, false)
            }
            if waitResult == waitEvent0 + 1 {
                return
            }
            guard waitResult == waitEvent0 else {
                return
            }
            var netEvents = WSANETWORKEVENTS()
            _ = WSAEnumNetworkEvents(handles.listenSocket, handles.acceptEvent, &netEvents)
            guard let activeServer = getServer(), !activeServer.isStopped else { return }
            activeServer.acceptPendingConnectionsWinSock(listenSocket: handles.listenSocket)
        }
    }

    private func acceptPendingConnectionsWinSock(listenSocket: SOCKET) {
        while !isStopped {
            var peer = SOCKADDR_IN()
            var peerLen = Int32(MemoryLayout<SOCKADDR_IN>.size)
            let clientSocket: SOCKET = withUnsafeMutablePointer(to: &peer) { ptr in
                ptr.withMemoryRebound(to: SOCKADDR.self, capacity: 1) { sockPtr in
                    accept(listenSocket, sockPtr, &peerLen)
                }
            }
            if clientSocket == kInvalidSocket {
                let err = WSAGetLastError()
                if err == WSAEINTR { continue }
                return
            }
            let peerIPv4 = ntohl(peer.sin_addr.S_un.S_addr)
            guard peer.sin_family == ADDRESS_FAMILY(AF_INET), Self.isLoopbackIPv4(peerIPv4) else {
                _ = closesocket(clientSocket)
                continue
            }
            guard acquireClientSlot() else {
                _ = closesocket(clientSocket)
                continue
            }
            let handles = self.handles
            clientQueue.async { [weak self] in
                // Retain `handles` until after `closesocket(clientSocket)` completes so `WSACleanup()`
                // cannot tear down WinSock while this client socket is still open.
                defer { _ = handles }
                guard let self else {
                    _ = shutdown(clientSocket, kWinShutdownBoth)
                    _ = closesocket(clientSocket)
                    return
                }
                defer { self.releaseClientSlot() }
                self.handleClientWinSock(clientSocket)
            }
        }
    }

    private func handleClientWinSock(_ clientSocket: SOCKET) {
        defer {
            _ = shutdown(clientSocket, kWinShutdownBoth)
            _ = closesocket(clientSocket)
        }

        // Accepted sockets inherit WSAEventSelect/non-blocking mode from the listener; restore blocking mode so SO_RCVTIMEO applies.
        _ = WSAEventSelect(clientSocket, nil, 0)
        var nonBlocking: u_long = 0
        _ = ioctlsocket(clientSocket, kFionbio, &nonBlocking)

        var timeoutMs: DWORD = 5_000
        _ = withUnsafeBytes(of: &timeoutMs) { raw in
            let ptr = raw.baseAddress?.assumingMemoryBound(to: CChar.self)
            _ = setsockopt(clientSocket, SOL_SOCKET, SO_RCVTIMEO, ptr, Int32(raw.count))
            _ = setsockopt(clientSocket, SOL_SOCKET, SO_SNDTIMEO, ptr, Int32(raw.count))
        }

        var requestData = Data()
        var buffer = [CChar](repeating: 0, count: 4096)
        while !isStopped && requestData.count < 16_384 {
            let n: Int32 = buffer.withUnsafeMutableBufferPointer { buf in
                guard let base = buf.baseAddress else { return -1 }
                return recv(clientSocket, base, Int32(buf.count), 0)
            }
            if n < 0 {
                if WSAGetLastError() == WSAEINTR { continue }
                break
            }
            if n == 0 { break }
            buffer.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    requestData.append(base.assumingMemoryBound(to: UInt8.self), count: Int(n))
                }
            }
            if requestData.range(of: Data("\r\n\r\n".utf8)) != nil
                || requestData.range(of: Data("\n\n".utf8)) != nil {
                break
            }
        }

        guard !requestData.isEmpty, !isStopped else { return }
        let outcome = processRequestData(requestData)
        sendResponseWinSock(clientSocket, status: outcome.status, html: outcome.html)
        if let result = outcome.finishResult {
            finish(with: result)
        }
    }

    private func sendResponseWinSock(_ clientSocket: SOCKET, status: String, html: String) {
        let payload = Self.httpResponsePayload(status: status, html: html)
        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return }
            var sent = 0
            while sent < payload.count {
                let chunk = min(payload.count - sent, 64 * 1024)
                let n = send(clientSocket, base.advanced(by: sent), Int32(chunk), 0)
                if n < 0 {
                    if WSAGetLastError() == WSAEINTR { continue }
                    break
                }
                if n == 0 { break }
                sent += Int(n)
            }
        }
    }

    private static func wsaErrorMessage(_ call: String) -> String {
        let code = WSAGetLastError()
        var rawBuffer: LPWSTR?
        let flags = DWORD(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS)
        let length = withUnsafeMutablePointer(to: &rawBuffer) { ptr -> DWORD in
            ptr.withMemoryRebound(to: WCHAR.self, capacity: 1) { wptr in
                FormatMessageW(flags, nil, DWORD(bitPattern: code), 0, wptr, 0, nil)
            }
        }
        if length > 0, let buffer = rawBuffer {
            defer { LocalFree(buffer) }
            let text = String(decoding: UnsafeBufferPointer(start: buffer, count: Int(length)), as: UTF16.self)
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !text.isEmpty {
                return "\(call) failed (WSA error \(code): \(text))"
            }
        }
        return "\(call) failed (WSA error \(code))"
    }
    #else
    private static func startPOSIX(expectedState: String?) throws -> GoogleLoopbackServer {
        #if canImport(Darwin)
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #else
        let fd = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else {
            throw GoogleAuthError.loopbackFailed(Self.errnoMessage("socket"))
        }

        var closedOnError = true
        defer {
            if closedOnError {
                #if canImport(Darwin)
                Darwin.close(fd)
                #else
                Glibc.close(fd)
                #endif
            }
        }

        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        #if canImport(Darwin)
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif

        var addr = sockaddr_in()
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: loopbackIPv4HostOrder.bigEndian)

        let bindResult: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            throw GoogleAuthError.loopbackFailed(Self.errnoMessage("bind"))
        }

        guard listen(fd, 8) == 0 else {
            throw GoogleAuthError.loopbackFailed(Self.errnoMessage("listen"))
        }

        var bound = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult: Int32 = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                getsockname(fd, sockPtr, &boundLen)
            }
        }
        guard nameResult == 0 else {
            throw GoogleAuthError.loopbackFailed(Self.errnoMessage("getsockname"))
        }

        let assignedPort = UInt16(bigEndian: bound.sin_port)
        guard assignedPort > 0 else {
            throw GoogleAuthError.loopbackFailed("macOS didn't assign a local callback port.")
        }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        closedOnError = false
        return GoogleLoopbackServer(fd: fd, port: assignedPort, expectedState: expectedState)
    }

    private func acceptPendingConnections() {
        while !isStopped {
            var peer = sockaddr_in()
            var peerLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD: Int32 = withUnsafeMutablePointer(to: &peer) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(listenFD, sockPtr, &peerLen)
                }
            }
            if clientFD < 0 {
                if errno == EINTR { continue }
                return
            }
            let peerIPv4 = UInt32(bigEndian: peer.sin_addr.s_addr)
            guard peer.sin_family == sa_family_t(AF_INET), Self.isLoopbackIPv4(peerIPv4) else {
                #if canImport(Darwin)
                Darwin.close(clientFD)
                #else
                Glibc.close(clientFD)
                #endif
                continue
            }
            guard acquireClientSlot() else {
                #if canImport(Darwin)
                Darwin.close(clientFD)
                #else
                Glibc.close(clientFD)
                #endif
                continue
            }
            clientQueue.async { [weak self] in
                guard let self else {
                    shutdown(clientFD, Int32(SHUT_RDWR))
                    #if canImport(Darwin)
                    Darwin.close(clientFD)
                    #else
                    Glibc.close(clientFD)
                    #endif
                    return
                }
                defer { self.releaseClientSlot() }
                self.handleClient(clientFD)
            }
        }
    }

    private func handleClient(_ clientFD: Int32) {
        defer {
            shutdown(clientFD, Int32(SHUT_RDWR))
            #if canImport(Darwin)
            Darwin.close(clientFD)
            #else
            Glibc.close(clientFD)
            #endif
        }

        // Accepted sockets on Darwin inherit O_NONBLOCK from the listener; clear it so recv() waits cleanly up to SO_RCVTIMEO.
        let clientFlags = fcntl(clientFD, F_GETFL, 0)
        if clientFlags >= 0 {
            _ = fcntl(clientFD, F_SETFL, clientFlags & ~O_NONBLOCK)
        }

        #if canImport(Darwin)
        var one: Int32 = 1
        _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        _ = setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var requestData = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while !isStopped && requestData.count < 16_384 {
            let n = recv(clientFD, &buffer, buffer.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                break
            }
            if n == 0 { break }
            requestData.append(buffer, count: n)
            if requestData.range(of: Data("\r\n\r\n".utf8)) != nil
                || requestData.range(of: Data("\n\n".utf8)) != nil {
                break
            }
        }

        guard !requestData.isEmpty, !isStopped else { return }
        let outcome = processRequestData(requestData)
        sendResponse(clientFD, status: outcome.status, html: outcome.html)
        if let result = outcome.finishResult {
            finish(with: result)
        }
    }

    private func sendResponse(_ clientFD: Int32, status: String, html: String) {
        let payload = Self.httpResponsePayload(status: status, html: html)
        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < payload.count {
                #if canImport(Darwin)
                let n = Darwin.send(clientFD, base.advanced(by: sent), payload.count - sent, 0)
                #else
                let n = Glibc.send(clientFD, base.advanced(by: sent), payload.count - sent, Int32(MSG_NOSIGNAL))
                #endif
                if n < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if n == 0 { break }
                sent += n
            }
        }
    }

    private static func errnoMessage(_ call: String) -> String {
        let code = errno
        let msg = String(cString: strerror(code))
        return "\(call) failed (errno \(code): \(msg))"
    }
    #endif

    // MARK: - Callback Lifecycle

    public func waitForCallback(expectedState: String) async throws -> GoogleOAuthCallback {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<GoogleOAuthCallback, Error>) in
                let immediate: Result<GoogleOAuthCallback, Error>? = lock.withLock {
                    if self.expectedState == nil {
                        self.expectedState = expectedState
                    }
                    if let buffered = bufferedResult {
                        bufferedResult = nil
                        if case .success(let cb) = buffered, !Self.constantTimeEquals(cb.state ?? "", expectedState) {
                            return .failure(GoogleAuthError.stateMismatch)
                        }
                        return buffered
                    }
                    if stopped || Task.isCancelled {
                        stopped = true
                        return .failure(CancellationError())
                    }
                    self.continuation = continuation
                    return nil
                }
                if let immediate {
                    stopListener()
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

    private func stopListener() {
        #if os(Windows)
        handles.signalStop()
        #else
        source.cancel()
        #endif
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
        stopListener()
        pending?.resume(with: result)
    }

    // MARK: - Platform-Independent Request Processing

    private struct RequestOutcome {
        let status: String
        let html: String
        let finishResult: Result<GoogleOAuthCallback, Error>?
    }

    private func processRequestData(_ requestData: Data) -> RequestOutcome {
        // RFC 9110/9112 HTTP headers are ISO-8859-1 octets; strict UTF-8 fails when another local app left non-UTF-8
        // cookies on 127.0.0.1 or when the 16 KB cap splits a multi-byte Cookie header.
        let requestText = String(data: requestData, encoding: .isoLatin1) ?? String(decoding: requestData, as: UTF8.self)

        if Self.hasNonLoopbackHostHeader(requestText, expectedPort: port) {
            return RequestOutcome(
                status: "403 Forbidden",
                html: Self.htmlPage(
                    title: "Request blocked",
                    body: "Woozy Mail only accepts local sign-in callbacks from this device.",
                    ok: false
                ),
                finishResult: nil
            )
        }

        guard let parsed = Self.parseHTTPRequest(requestText, expectedPort: port) else {
            return RequestOutcome(
                status: "400 Bad Request",
                html: Self.htmlPage(
                    title: "Sign-in link couldn't be read",
                    body: "Please return to Woozy Mail and try again.",
                    ok: false
                ),
                finishResult: nil
            )
        }

        // Ignore browser favicon/preflight requests without ending the wait.
        if parsed.path != "/callback" {
            return RequestOutcome(
                status: "404 Not Found",
                html: "<!doctype html><title>Not Found</title>",
                finishResult: nil
            )
        }

        let expected = lock.withLock { expectedState }
        if let expected, !Self.constantTimeEquals(parsed.callback.state ?? "", expected) {
            // Reject stale tabs or probes with 400 without tearing down the active sign-in listener.
            return RequestOutcome(
                status: "400 Bad Request",
                html: Self.htmlPage(
                    title: "Sign-in didn't match",
                    body: "This browser reply didn't match the active Woozy Mail sign-in. Close this tab and finish in the active sign-in window.",
                    ok: false
                ),
                finishResult: nil
            )
        }

        if let err = parsed.callback.error {
            let desc = parsed.callback.errorDescription?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let declined = err.lowercased() == "access_denied" && desc.isEmpty
            return RequestOutcome(
                status: "200 OK",
                html: Self.htmlPage(
                    title: declined ? "Sign-in cancelled" : "Google couldn't finish sign-in",
                    body: declined ? "No account was connected. You can close this tab and return to Woozy Mail."
                                   : "You can close this tab and check Woozy Mail for details.",
                    ok: false
                ),
                finishResult: .success(parsed.callback)
            )
        }

        guard let code = parsed.callback.code, !code.isEmpty else {
            return RequestOutcome(
                status: "400 Bad Request",
                html: Self.htmlPage(
                    title: "Missing sign-in code",
                    body: "Google's reply didn't include a sign-in code. Return to Woozy Mail and try again.",
                    ok: false
                ),
                finishResult: nil
            )
        }

        return RequestOutcome(
            status: "200 OK",
            html: Self.htmlPage(
                title: "Sign-in received",
                body: "Return to Woozy Mail to finish connecting your account. You can close this tab.",
                ok: true
            ),
            finishResult: .success(parsed.callback)
        )
    }

    /// Constant-time UTF-8 comparison for OAuth `state` verification.
    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in a.indices {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    private static func httpResponsePayload(status: String, html: String) -> Data {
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
        return payload
    }

    /// True only for IPv4 loopback addresses in `127.0.0.0/8` (host byte order).
    static func isLoopbackIPv4(_ hostOrderIPv4: UInt32) -> Bool {
        (hostOrderIPv4 & 0xFF00_0000) == 0x7F00_0000
    }

    /// Validates an HTTP `Host` header against loopback-only origins (`127.0.0.1`, `localhost`, `[::1]`) to block DNS rebinding.
    static func isLoopbackHost(_ rawHost: String, expectedPort: UInt16? = nil) -> Bool {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "@" }) else {
            return false
        }
        let host: String
        let portPart: String?
        if trimmed.hasPrefix("[") {
            guard let close = trimmed.firstIndex(of: "]") else { return false }
            host = String(trimmed[...close])
            let after = trimmed[trimmed.index(after: close)...]
            if after.isEmpty {
                portPart = nil
            } else if after.hasPrefix(":") {
                portPart = String(after.dropFirst())
            } else {
                return false
            }
        } else if let colon = trimmed.firstIndex(of: ":") {
            // Reject multiple colons outside brackets.
            if trimmed[trimmed.index(after: colon)...].contains(":") { return false }
            host = String(trimmed[..<colon])
            portPart = String(trimmed[trimmed.index(after: colon)...])
        } else {
            host = trimmed
            portPart = nil
        }

        guard host == "127.0.0.1" || host == "localhost" || host == "[::1]" else {
            return false
        }
        if let portPart {
            guard !portPart.isEmpty,
                  portPart.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let parsedPort = UInt16(portPart),
                  parsedPort > 0 else {
                return false
            }
            if let expectedPort, parsedPort != expectedPort {
                return false
            }
        }
        return true
    }

    /// Extracts all `Host` header values from the HTTP header block (before the blank line).
    private static func hostHeaderValues(in raw: String) -> [String] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let headerBlock = normalized.components(separatedBy: "\n\n").first ?? normalized
        let lines = headerBlock.split(separator: "\n", omittingEmptySubsequences: false)
        var values: [String] = []
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            if name == "host" {
                values.append(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            }
        }
        return values
    }

    static func hasNonLoopbackHostHeader(_ raw: String, expectedPort: UInt16? = nil) -> Bool {
        let hosts = hostHeaderValues(in: raw)
        guard !hosts.isEmpty else { return false }
        if hosts.count > 1 { return true }
        return !isLoopbackHost(hosts[0], expectedPort: expectedPort)
    }

    /// Parses the first line of an HTTP GET request (`GET /callback?code=...&state=... HTTP/1.1`), rejecting non-GET
    /// methods, non-origin targets, and any non-loopback `Host` header.
    static func parseHTTPRequest(_ raw: String, expectedPort: UInt16? = nil) -> (path: String, callback: GoogleOAuthCallback)? {
        guard !hasNonLoopbackHostHeader(raw, expectedPort: expectedPort) else { return nil }
        guard let firstLine = raw.split(whereSeparator: \.isNewline).first else { return nil }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, parts[0].uppercased() == "GET" else { return nil }
        let target = String(parts[1])
        guard target.hasPrefix("/"), !target.hasPrefix("//") else { return nil }
        guard let components = URLComponents(string: "http://127.0.0.1" + target),
              components.host == "127.0.0.1" else { return nil }
        var code: String?
        var state: String?
        var error: String?
        var errorDescription: String?
        for item in components.percentEncodedQueryItems ?? [] {
            let decodedName = Self.decodeFormQueryComponent(item.name)
            let decodedValue = item.value.map(Self.decodeFormQueryComponent)
            switch decodedName {
            case "code": code = decodedValue
            case "state": state = decodedValue
            case "error": error = decodedValue
            case "error_description": errorDescription = decodedValue
            default: break
            }
        }
        return (components.path, GoogleOAuthCallback(code: code, state: state, error: error, errorDescription: errorDescription))
    }

    /// Decodes an `application/x-www-form-urlencoded` query component (`+` -> space, `%XX` -> UTF-8).
    private static func decodeFormQueryComponent(_ raw: String) -> String {
        let withSpaces = raw.replacingOccurrences(of: "+", with: "%20")
        return withSpaces.removingPercentEncoding ?? raw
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
