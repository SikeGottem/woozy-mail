// Tests native Google OAuth 2.0 (PKCE, portable SHA-256, config resolution, loopback server parsing/non-loopback rejection/port binding/cancellation, token refresh & 401 coalescing, sign-out) and the direct Gmail REST API provider & MIME builder.
#if canImport(CryptoKit)
import CryptoKit
#endif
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
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

private final class MockGoogleHTTP: GoogleHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: @Sendable (GoogleHTTPRequest) throws -> GoogleHTTPResponse
    private var recorded: [GoogleHTTPRequest] = []

    init(_ handler: @escaping @Sendable (GoogleHTTPRequest) throws -> GoogleHTTPResponse) {
        self.handler = handler
    }

    var requests: [GoogleHTTPRequest] { lock.withLock { recorded } }

    func send(_ request: GoogleHTTPRequest) async throws -> GoogleHTTPResponse {
        lock.withLock { recorded.append(request) }
        return try handler(request)
    }
}

private final class MockCallback: GoogleCallbackSession, @unchecked Sendable {
    let redirectURI = "http://127.0.0.1:49999/callback"
    let builder: @Sendable (String) async throws -> GoogleOAuthCallback
    init(_ builder: @escaping @Sendable (String) async throws -> GoogleOAuthCallback) { self.builder = builder }
    func waitForCallback(expectedState: String) async throws -> GoogleOAuthCallback { try await builder(expectedState) }
    func cancel() {}
}

/// Sends a raw HTTP payload directly to 127.0.0.1:<port> over TCP (used to test forged Host headers and malformed requests).
private func sendRawLoopbackTCP(port: UInt16, payload: String) throws -> String {
    #if os(Windows)
    var wsa = WSADATA()
    guard WSAStartup(WORD(0x0202), &wsa) == 0 else { throw MailError("WSAStartup failed") }
    defer { _ = WSACleanup() }
    let sock = socket(AF_INET, SOCK_STREAM, 0)
    guard sock != ~SOCKET(0) else { throw MailError("socket failed") }
    defer { _ = closesocket(sock) }
    var addr = SOCKADDR_IN()
    addr.sin_family = ADDRESS_FAMILY(AF_INET)
    addr.sin_port = htons(port)
    addr.sin_addr.S_un.S_addr = htonl(0x7F00_0001)
    let connected = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: SOCKADDR.self, capacity: 1) {
            connect(sock, $0, Int32(MemoryLayout<SOCKADDR_IN>.size))
        }
    }
    guard connected == 0 else { throw MailError("connect failed") }
    let bytes = Array(payload.utf8)
    _ = bytes.withUnsafeBytes { raw in
        send(sock, raw.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(raw.count), 0)
    }
    var out = Data()
    var buf = [CChar](repeating: 0, count: 4096)
    while true {
        let n = buf.withUnsafeMutableBufferPointer { b in
            recv(sock, b.baseAddress, Int32(b.count), 0)
        }
        if n <= 0 { break }
        buf.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                out.append(base.assumingMemoryBound(to: UInt8.self), count: Int(n))
            }
        }
    }
    return String(decoding: out, as: UTF8.self)
    #else
    #if canImport(Darwin)
    let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    #else
    let fd = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
    #endif
    guard fd >= 0 else { throw MailError("socket failed") }
    defer {
        #if canImport(Darwin)
        Darwin.close(fd)
        #else
        Glibc.close(fd)
        #endif
    }
    var addr = sockaddr_in()
    #if canImport(Darwin)
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    addr.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
    let connected = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard connected == 0 else { throw MailError("connect failed") }
    let data = Data(payload.utf8)
    data.withUnsafeBytes { raw in
        if let base = raw.baseAddress {
            _ = send(fd, base, raw.count, 0)
        }
    }
    var out = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    while true {
        let n = recv(fd, &buf, buf.count, 0)
        if n <= 0 { break }
        out.append(buf, count: n)
    }
    return String(decoding: out, as: UTF8.self)
    #endif
}

@Suite struct GoogleOAuthTests {
    @Test func parsesInstalledWebAndFlatOAuthJSON() throws {
        let installed = Data(#"{"installed":{"client_id":"111.apps.googleusercontent.com","client_secret":"sec1"}}"#.utf8)
        let parsed1 = try #require(GoogleOAuthConfig.parse(installed))
        #expect(parsed1.clientID == "111.apps.googleusercontent.com" && parsed1.clientSecret == "sec1")

        let web = Data(#"{"web":{"client_id":"333.apps.googleusercontent.com"}}"#.utf8)
        let parsedWeb = try #require(GoogleOAuthConfig.parse(web))
        #expect(parsedWeb.clientID == "333.apps.googleusercontent.com" && parsedWeb.clientSecret == nil)

        let flat = Data(#"{"client_id":"222.apps.googleusercontent.com","client_secret":"sec2"}"#.utf8)
        let parsed2 = try #require(GoogleOAuthConfig.parse(flat))
        #expect(parsed2.clientID == "222.apps.googleusercontent.com" && parsed2.clientSecret == "sec2")

        let invalid = Data(#"{"client_id":"not-a-google-id"}"#.utf8)
        #expect(GoogleOAuthConfig.parse(invalid) == nil)
    }

    @Test func resolvesConfigWithEnvOverFileOverInfoPlist() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-oauth-cfg-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let plist: [String: Any] = [
            GoogleOAuthConfig.infoPlistClientIDKey: "plist.apps.googleusercontent.com",
            GoogleOAuthConfig.infoPlistClientSecretKey: "plist-secret",
        ]
        #expect(GoogleOAuthConfig.resolve(home: home, environment: [:], infoDictionary: plist, checkGogFallback: false)?.clientID == "plist.apps.googleusercontent.com")

        try GoogleOAuthConfig.save(GoogleOAuthClient(clientID: "file.apps.googleusercontent.com", clientSecret: "file-sec"), home: home)
        #expect(GoogleOAuthConfig.resolve(home: home, environment: [:], infoDictionary: plist, checkGogFallback: false)?.clientID == "file.apps.googleusercontent.com")

        let env = ["WOOZY_GOOGLE_CLIENT_ID": "env.apps.googleusercontent.com", "WOOZY_GOOGLE_CLIENT_SECRET": "env-sec"]
        #expect(GoogleOAuthConfig.resolve(home: home, environment: env, infoDictionary: plist, checkGogFallback: false)?.clientID == "env.apps.googleusercontent.com")
    }

    @Test func pkceAndPortableSHA256MatchRFC7636AndFIPS180_4() {
        // RFC 7636 Appendix B official PKCE S256 test vector.
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        #expect(GoogleAuth.pkceChallenge(for: verifier) == expectedChallenge)
        #expect(GoogleAuth.base64URL(GooglePortableSHA256.hash(Data(verifier.utf8))) == expectedChallenge)

        // FIPS 180-4 / NIST SHA-256 test vectors across block-size boundaries.
        func hex(_ data: Data) -> String {
            data.map { String(format: "%02x", $0) }.joined()
        }
        #expect(hex(GooglePortableSHA256.hash(Data())) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(hex(GooglePortableSHA256.hash(Data("abc".utf8))) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(hex(GooglePortableSHA256.hash(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")

        #if canImport(CryptoKit)
        for length in [0, 1, 55, 56, 63, 64, 65, 128, 1024] {
            let sample = Data((0..<length).map { UInt8(($0 * 37 + 13) & 0xff) })
            #expect(GooglePortableSHA256.hash(sample) == Data(SHA256.hash(data: sample)))
        }
        #endif
    }

    @Test func randomBase64URLAndAllowedAuthorizationURLValidation() {
        let token1 = GoogleAuth.randomBase64URL(byteCount: 32)
        let token2 = GoogleAuth.randomBase64URL(byteCount: 32)
        #expect(token1.count == 43)
        #expect(token1 != token2)
        #expect(!token1.contains("+") && !token1.contains("/") && !token1.contains("="))

        let authURL = GoogleAuth.authorizationURL(
            clientID: "123.apps.googleusercontent.com",
            redirectURI: "http://127.0.0.1:49999/callback",
            state: "st-1",
            codeChallenge: "ch-1",
            loginHint: "user@gmail.com"
        )
        #expect(GoogleAuth.isAllowedAuthorizationURL(authURL))
        #expect(authURL.absoluteString.contains("code_challenge_method=S256"))
        #expect(authURL.absoluteString.contains("login_hint=user%40gmail.com"))

        #expect(!GoogleAuth.isAllowedAuthorizationURL(URL(string: "http://accounts.google.com/o/oauth2/v2/auth")!))
        #expect(!GoogleAuth.isAllowedAuthorizationURL(URL(string: "https://evil.example.com/auth")!))
        #expect(!GoogleAuth.isAllowedAuthorizationURL(URL(string: "file:///etc/passwd")!))
    }

    @Test func parsesLoopbackHTTPRequestAndRejectsNonLoopbackOrMalformedRequests() throws {
        let raw = "GET /callback?state=xyz123&code=4%2F0Afge HTTP/1.1\r\nHost: 127.0.0.1:49999\r\n\r\n"
        let parsed = try #require(GoogleLoopbackServer.parseHTTPRequest(raw))
        #expect(parsed.path == "/callback")
        #expect(parsed.callback.state == "xyz123")
        #expect(parsed.callback.code == "4/0Afge")

        let errorReq = "GET /callback?state=st9&error=access_denied&error_description=User%20cancelled HTTP/1.1\r\nHost: localhost:49999\r\n\r\n"
        let parsedErr = try #require(GoogleLoopbackServer.parseHTTPRequest(errorReq, expectedPort: 49999))
        #expect(parsedErr.callback.error == "access_denied")
        #expect(parsedErr.callback.errorDescription == "User cancelled")
        #expect(parsedErr.callback.state == "st9")

        let ipv6Host = "GET /callback?code=c1&state=s1 HTTP/1.1\r\nHost: [::1]:49999\r\n\r\n"
        #expect(GoogleLoopbackServer.parseHTTPRequest(ipv6Host, expectedPort: 49999)?.callback.code == "c1")

        let favicon = try #require(GoogleLoopbackServer.parseHTTPRequest("GET /favicon.ico HTTP/1.1\r\n\r\n"))
        #expect(favicon.path == "/favicon.ico")

        // Non-GET methods and unsafe request targets are rejected.
        #expect(GoogleLoopbackServer.parseHTTPRequest("POST /callback?code=1&state=2 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n") == nil)
        #expect(GoogleLoopbackServer.parseHTTPRequest("GET //evil.com/callback?code=1 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n") == nil)
        #expect(GoogleLoopbackServer.parseHTTPRequest("GET @evil.com/callback?code=1 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n") == nil)

        // Non-loopback Host headers (DNS rebinding) and duplicate Host headers are rejected.
        #expect(GoogleLoopbackServer.parseHTTPRequest("GET /callback?code=1&state=2 HTTP/1.1\r\nHost: evil.example.com:49999\r\n\r\n") == nil)
        #expect(GoogleLoopbackServer.parseHTTPRequest("GET /callback?code=1&state=2 HTTP/1.1\r\nHost: 127.0.0.1.evil.com\r\n\r\n") == nil)
        #expect(GoogleLoopbackServer.parseHTTPRequest("GET /callback?code=1&state=2 HTTP/1.1\r\nHost: 192.168.1.10:49999\r\n\r\n") == nil)
        #expect(GoogleLoopbackServer.parseHTTPRequest("GET /callback?code=1&state=2 HTTP/1.1\r\nHost: 127.0.0.1:49999\r\nHost: evil.com\r\n\r\n") == nil)
        #expect(GoogleLoopbackServer.parseHTTPRequest("GET /callback?code=1&state=2 HTTP/1.1\r\nHost: 127.0.0.1:12345\r\n\r\n", expectedPort: 49999) == nil)
    }

    @Test func loopbackIPv4AndHostValidatorsEnforceStrictLoopback() {
        #expect(GoogleLoopbackServer.isLoopbackIPv4(0x7F00_0001)) // 127.0.0.1
        #expect(GoogleLoopbackServer.isLoopbackIPv4(0x7F00_0002)) // 127.0.0.2
        #expect(!GoogleLoopbackServer.isLoopbackIPv4(0x0000_0000)) // 0.0.0.0
        #expect(!GoogleLoopbackServer.isLoopbackIPv4(0x0A00_0001)) // 10.0.0.1
        #expect(!GoogleLoopbackServer.isLoopbackIPv4(0xC0A8_0101)) // 192.168.1.1
        #expect(!GoogleLoopbackServer.isLoopbackIPv4(0x0808_0808)) // 8.8.8.8

        #expect(GoogleLoopbackServer.isLoopbackHost("127.0.0.1"))
        #expect(GoogleLoopbackServer.isLoopbackHost("127.0.0.1:54321", expectedPort: 54321))
        #expect(GoogleLoopbackServer.isLoopbackHost("LOCALHOST:54321", expectedPort: 54321))
        #expect(GoogleLoopbackServer.isLoopbackHost("[::1]:54321", expectedPort: 54321))
        #expect(!GoogleLoopbackServer.isLoopbackHost("127.0.0.1:54322", expectedPort: 54321))
        #expect(!GoogleLoopbackServer.isLoopbackHost("127.0.0.1:0"))
        #expect(!GoogleLoopbackServer.isLoopbackHost("127.0.0.1:99999"))
        #expect(!GoogleLoopbackServer.isLoopbackHost("127.0.0.1:abc"))
        #expect(!GoogleLoopbackServer.isLoopbackHost("localhost.attacker.test"))
        #expect(!GoogleLoopbackServer.isLoopbackHost("127.0.0.1@evil.com"))
        #expect(!GoogleLoopbackServer.isLoopbackHost(""))
    }

    @Test func liveLoopbackServerBindsDistinctPortsAndReceivesRealHTTPGoogleCallback() async throws {
        let server = try await GoogleLoopbackServer.start()
        defer { server.cancel() }
        let other = try await GoogleLoopbackServer.start()
        defer { other.cancel() }
        #expect(server.port > 0)
        #expect(other.port > 0)
        #expect(server.port != other.port)
        #expect(server.redirectURI == "http://127.0.0.1:\(server.port)/callback")

        let waitTask = Task { try await server.waitForCallback(expectedState: "state-live-1") }
        let http = GoogleURLSessionHTTP(timeout: 10)

        // Forged non-loopback Host header is blocked with 403 without breaking the pending wait.
        let forgedReply = try sendRawLoopbackTCP(
            port: server.port,
            payload: "GET /callback?code=STOLEN&state=state-live-1 HTTP/1.1\r\nHost: evil.example.com:\(server.port)\r\nConnection: close\r\n\r\n"
        )
        #expect(forgedReply.hasPrefix("HTTP/1.1 403 Forbidden"))

        // Send a favicon request to verify it's ignored cleanly without breaking the wait.
        let favResp = try await http.send(GoogleHTTPRequest(method: "GET", url: URL(string: "http://127.0.0.1:\(server.port)/favicon.ico")!))
        #expect(favResp.status == 404)

        let callbackURL = URL(string: "\(server.redirectURI)?code=AUTH-LIVE-99&state=state-live-1")!
        let resp = try await http.send(GoogleHTTPRequest(method: "GET", url: callbackURL))
        #expect(resp.status == 200)
        #expect(String(decoding: resp.body, as: UTF8.self).contains("Connected to Woozy Mail"))

        let callback = try await waitTask.value
        #expect(callback.code == "AUTH-LIVE-99")
        #expect(callback.state == "state-live-1")
    }

    @Test func liveLoopbackServerRejectsStateMismatchAndHandlesCancelAndDecline() async throws {
        // State mismatch over live HTTP returns 400 and fails waiter with .stateMismatch.
        let mismatchServer = try await GoogleLoopbackServer.start()
        defer { mismatchServer.cancel() }
        let mismatchTask = Task { try await mismatchServer.waitForCallback(expectedState: "expected-xyz") }
        while !mismatchServer.hasExpectedState { await Task.yield() }
        let http = GoogleURLSessionHTTP(timeout: 10)
        let badResp = try await http.send(GoogleHTTPRequest(
            method: "GET",
            url: URL(string: "\(mismatchServer.redirectURI)?code=C1&state=wrong-xyz")!
        ))
        #expect(badResp.status == 400)
        await #expect(throws: GoogleAuthError.stateMismatch) {
            _ = try await mismatchTask.value
        }

        // OAuth access_denied delivers callback with error="access_denied".
        let declineServer = try await GoogleLoopbackServer.start()
        defer { declineServer.cancel() }
        let declineTask = Task { try await declineServer.waitForCallback(expectedState: "st-dec") }
        while !declineServer.hasExpectedState { await Task.yield() }
        let decResp = try await http.send(GoogleHTTPRequest(
            method: "GET",
            url: URL(string: "\(declineServer.redirectURI)?error=access_denied&state=st-dec")!
        ))
        #expect(decResp.status == 200)
        #expect(String(decoding: decResp.body, as: UTF8.self).contains("Sign-in cancelled"))
        let decCb = try await declineTask.value
        #expect(decCb.error == "access_denied")

        // Explicit cancel() resumes waiting caller with CancellationError cleanly.
        let cancelServer = try await GoogleLoopbackServer.start()
        let cancelTask = Task { try await cancelServer.waitForCallback(expectedState: "st-cancel") }
        try await Task.sleep(nanoseconds: 25_000_000)
        cancelServer.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await cancelTask.value
        }

        // Swift Task cancellation cancels the loopback listener cleanly.
        let taskCancelServer = try await GoogleLoopbackServer.start()
        let outer = Task { try await taskCancelServer.waitForCallback(expectedState: "st-task-cancel") }
        try await Task.sleep(nanoseconds: 25_000_000)
        outer.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await outer.value
        }
    }

    @Test func signInExchangesPKCECodeStoresRefreshTokenAndRefreshes() async throws {
        let store = InMemoryGoogleTokenStore()
        let http = MockGoogleHTTP { req in
            if req.url.absoluteString.contains("/token") {
                if req.bodyString.contains("grant_type=authorization_code") {
                    #expect(req.bodyString.contains("code=CODE-42"))
                    #expect(req.bodyString.contains("code_verifier="))
                    return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-1","refresh_token":"RT-1","expires_in":3600}"#)
                }
                if req.bodyString.contains("grant_type=refresh_token") {
                    return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-2","expires_in":3600}"#)
                }
            }
            if req.url.absoluteString.contains("/userinfo") {
                return GoogleHTTPResponse(status: 200, json: #"{"email":"Ethan@Gmail.com"}"#)
            }
            if req.url.absoluteString.contains("/revoke") {
                return GoogleHTTPResponse(status: 200, json: "{}")
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let auth = GoogleAuth(
            client: GoogleOAuthClient(clientID: "123.apps.googleusercontent.com", clientSecret: "sec"),
            http: http,
            store: store,
            callbackFactory: { MockCallback { state in GoogleOAuthCallback(code: "CODE-42", state: state) } }
        )

        let email = try await auth.signIn { _ in }
        #expect(email == "ethan@gmail.com")
        #expect(try store.refreshToken(for: "ethan@gmail.com") == "RT-1")
        #expect(try await auth.accessToken(for: "ethan@gmail.com") == "AT-1")
        // 401 refresh with failedToken fetches AT-2
        #expect(try await auth.accessToken(for: "ethan@gmail.com", failedToken: "AT-1") == "AT-2")

        try await auth.signOut("ethan@gmail.com")
        #expect(try store.refreshToken(for: "ethan@gmail.com") == nil)
        #expect(http.requests.contains { $0.url.absoluteString.contains("/revoke") })
    }

    @Test func concurrentAccessTokenRefreshesCoalesceIntoSingleHTTPRequest() async throws {
        let store = InMemoryGoogleTokenStore(["ethan@gmail.com": "RT-coalesce"])
        let http = MockGoogleHTTP { req in
            if req.url.absoluteString.contains("/token") {
                Thread.sleep(forTimeInterval: 0.04)
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-fresh","expires_in":3600}"#)
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }
        let auth = GoogleAuth(
            client: GoogleOAuthClient(clientID: "123.apps.googleusercontent.com", clientSecret: "sec"),
            http: http,
            store: store
        )

        async let t1 = auth.accessToken(for: "ethan@gmail.com")
        async let t2 = auth.accessToken(for: "ethan@gmail.com")
        async let t3 = auth.accessToken(for: "ethan@gmail.com")
        let tokens = try await [t1, t2, t3]
        #expect(tokens == ["AT-fresh", "AT-fresh", "AT-fresh"])
        #expect(http.requests.count == 1)
    }

    @Test func signInThrowsOnStateMismatchDeclineAndCancellation() async throws {
        let client = GoogleOAuthClient(clientID: "123.apps.googleusercontent.com", clientSecret: "sec")
        let badState = GoogleAuth(
            client: client,
            http: MockGoogleHTTP { _ in GoogleHTTPResponse(status: 200, json: "{}") },
            store: InMemoryGoogleTokenStore(),
            callbackFactory: { MockCallback { _ in GoogleOAuthCallback(code: "CODE", state: "wrong-state") } }
        )
        await #expect(throws: GoogleAuthError.stateMismatch) {
            _ = try await badState.signIn { _ in }
        }

        let declined = GoogleAuth(
            client: client,
            http: MockGoogleHTTP { _ in GoogleHTTPResponse(status: 200, json: "{}") },
            store: InMemoryGoogleTokenStore(),
            callbackFactory: { MockCallback { state in GoogleOAuthCallback(state: state, error: "access_denied") } }
        )
        await #expect(throws: GoogleAuthError.declined) {
            _ = try await declined.signIn { _ in }
        }

        let cancelled = GoogleAuth(
            client: client,
            http: MockGoogleHTTP { _ in GoogleHTTPResponse(status: 200, json: "{}") },
            store: InMemoryGoogleTokenStore(),
            callbackFactory: { MockCallback { _ in throw CancellationError() } }
        )
        await #expect(throws: GoogleAuthError.cancelled) {
            _ = try await cancelled.signIn { _ in }
        }
    }
}

@Suite struct GmailAPIProviderTests {
    private let account = MailAccount(email: "ethan@gmail.com", kind: .gmail, label: "Personal", colorIndex: 0)

    private func makeAuth(http: GoogleHTTPSending) -> GoogleAuth {
        let store = InMemoryGoogleTokenStore(["ethan@gmail.com": "RT-1"])
        return GoogleAuth(client: GoogleOAuthClient(clientID: "123.apps.googleusercontent.com", clientSecret: "sec"), http: http, store: store)
    }

    @Test func fetchesInboxModifiesLabelsAndSendsReplyAndNew() async throws {
        let sampleThreadJSON = #"""
        {
          "id": "t-1",
          "messages": [
            {
              "id": "m-1",
              "threadId": "t-1",
              "labelIds": ["INBOX", "UNREAD"],
              "snippet": "Quick coffee?",
              "internalDate": "1765440000000",
              "payload": {
                "mimeType": "text/plain",
                "headers": [
                  {"name": "From", "value": "Maren <maren@example.com>"},
                  {"name": "To", "value": "ethan@gmail.com"},
                  {"name": "Subject", "value": "Coffee tomorrow"},
                  {"name": "Message-ID", "value": "<msg1@example.com>"}
                ],
                "body": {"data": "SGkgRXRoYW4sIGNvZmZlZSB0b21vcnJvdz8="}
              }
            }
          ]
        }
        """#

        let http = MockGoogleHTTP { req in
            let url = req.url.absoluteString
            if url.contains("oauth2.googleapis.com/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-live","expires_in":3600}"#)
            }
            if url.contains("/threads?q=") {
                return GoogleHTTPResponse(status: 200, json: #"{"threads":[{"id":"t-1","historyId":"1001"}]}"#)
            }
            if url.contains("/threads/t-1/modify") {
                return GoogleHTTPResponse(status: 200, json: #"{"id":"t-1"}"#)
            }
            if url.contains("/threads/t-1") {
                return GoogleHTTPResponse(status: 200, json: sampleThreadJSON)
            }
            if url.contains("/messages/send") {
                return GoogleHTTPResponse(status: 200, json: #"{"id":"sent-99","threadId":"t-1"}"#)
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let auth = makeAuth(http: http)
        let provider = GmailAPIProvider(account: account, auth: auth, http: http)

        let threads = try await provider.fetchInbox(limit: 20)
        #expect(threads.count == 1)
        #expect(threads[0].id == "t-1")
        #expect(threads[0].subject == "Coffee tomorrow")
        #expect(threads[0].isUnread)

        let searched = try await provider.search("coffee", limit: 10)
        #expect(searched.map(\.id) == ["t-1"])

        try await provider.archive(threadID: "t-1")
        try await provider.unarchive(threadID: "t-1")
        try await provider.markRead(threadID: "t-1")
        try await provider.markUnread(threadID: "t-1")
        try await provider.setStarred(threadID: "t-1", true)
        try await provider.setStarred(threadID: "t-1", false)

        let modifyReqs = http.requests.filter { $0.url.absoluteString.contains("/threads/t-1/modify") }
        #expect(modifyReqs.count == 6)
        #expect(modifyReqs[0].bodyString.contains("removeLabelIds") && modifyReqs[0].bodyString.contains("INBOX"))
        #expect(modifyReqs[1].bodyString.contains("addLabelIds") && modifyReqs[1].bodyString.contains("INBOX"))
        #expect(modifyReqs[2].bodyString.contains("removeLabelIds") && modifyReqs[2].bodyString.contains("UNREAD"))
        #expect(modifyReqs[3].bodyString.contains("addLabelIds") && modifyReqs[3].bodyString.contains("UNREAD"))
        #expect(modifyReqs[4].bodyString.contains("addLabelIds") && modifyReqs[4].bodyString.contains("STARRED"))
        #expect(modifyReqs[5].bodyString.contains("removeLabelIds") && modifyReqs[5].bodyString.contains("STARRED"))

        let sentID = try await provider.sendReply(threadID: "t-1", body: "Sounds great!", replyAll: false, attachments: [], answering: "m-1")
        #expect(sentID == "sent-99")
        let sendReq = try #require(http.requests.first { $0.url.absoluteString.contains("/messages/send") })
        #expect(sendReq.bodyString.contains(#""threadId":"t-1""#))

        let newID = try await provider.sendNew(to: ["maren@example.com"], cc: ["sam@example.com"], bcc: [], subject: "Hello", body: "Quick note", attachments: [])
        #expect(newID == "sent-99")
    }

    @Test func retries401TracksRateLimitsAndClassifiesServerErrors() async throws {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var calls = 0
            func current() -> Int { lock.withLock { calls } }
            func next() -> Int { lock.withLock { calls += 1; return calls } }
        }
        let counter = Counter()
        let http = MockGoogleHTTP { req in
            let url = req.url.absoluteString
            if url.contains("/token") {
                let count = counter.current()
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-\#(count)","expires_in":3600}"#)
            }
            if url.contains("/threads?q=") {
                let call = counter.next()
                if call == 1 {
                    return GoogleHTTPResponse(status: 401, json: #"{"error":{"message":"Invalid Credentials"}}"#)
                }
                if call == 2 {
                    return GoogleHTTPResponse(status: 200, json: #"{"threads":[]}"#)
                }
                return GoogleHTTPResponse(status: 429, headers: ["Retry-After": "120"], json: #"{"error":{"message":"Rate limit exceeded"}}"#)
            }
            return GoogleHTTPResponse(status: 503, json: "{}")
        }

        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let provider = GmailAPIProvider(account: account, auth: makeAuth(http: http), http: http, now: { clock })
        // First fetch hits 401, refreshes token, retries and succeeds with empty inbox.
        #expect(try await provider.fetchInbox(limit: 10).isEmpty)

        // Next fetch hits 429 with Retry-After and triggers cooldown.
        await #expect(throws: MailError.self) {
            _ = try await provider.fetchInbox(limit: 10)
        }
        #expect(provider.state.cooldownLeft(now: clock) != nil)

        // 503 maps to noAnswer=true so sends know delivery is uncertain.
        let err503 = GmailAPIProvider.error(from: GoogleHTTPResponse(status: 503), email: account.email)
        #expect(err503.noAnswer)
    }

    @Test func downloadsQuarantinesAndCachesAttachmentSafely() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-gmail-att-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let http = MockGoogleHTTP { req in
            if req.url.absoluteString.contains("/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-live","expires_in":3600}"#)
            }
            if req.url.absoluteString.contains("/attachments/att-1") {
                return GoogleHTTPResponse(status: 200, json: #"{"data":"SGVsbG8gd29ybGQ"}"#)
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let provider = GmailAPIProvider(account: account, auth: makeAuth(http: http), http: http, files: dir)
        let fileURL = try await provider.attachment(messageID: "m-1", attachmentID: "att-1", name: "../../notes.txt")
        #expect(fileURL.lastPathComponent == "notes.txt")
        #expect(fileURL.standardizedFileURL.path.hasPrefix(dir.standardizedFileURL.path))
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "Hello world")
        #expect(Quarantine.isMarked(fileURL))

        // Second request reuses cached file without hitting Gmail again.
        let cachedURL = try await provider.attachment(messageID: "m-1", attachmentID: "att-1", name: "../../notes.txt")
        #expect(cachedURL == fileURL)
        #expect(http.requests.filter { $0.url.absoluteString.contains("/attachments/att-1") }.count == 1)
    }

    @Test func mimeBuilderBuildsPlainAndMultipartMessagesWithPortableMIMETypes() throws {
        // Plain UTF-8 message with RFC 2047 subject, In-Reply-To, and References filtering.
        let rawPlain = try GmailMIMEBuilder.buildRaw(
            from: "ethan@gmail.com",
            to: ["maren@example.com"],
            cc: ["sam@example.com"],
            bcc: ["secret@example.com"],
            subject: "Café notes — résumé",
            body: "Hi Maren,\nPrice is 100% = $50.\nLine with trailing space ",
            inReplyTo: "<msg1@example.com>",
            references: ["<root@example.com>", "not-a-valid-id", "<msg1@example.com>"],
            date: Date(timeIntervalSince1970: 1_765_440_000)
        )
        let decodedPlain = try #require(GmailAPIProvider.decodeBase64URL(rawPlain).flatMap { String(data: $0, encoding: .utf8) })
        #expect(decodedPlain.contains("From: ethan@gmail.com\r\n"))
        #expect(decodedPlain.contains("To: maren@example.com\r\n"))
        #expect(decodedPlain.contains("Cc: sam@example.com\r\n"))
        #expect(decodedPlain.contains("Bcc: secret@example.com\r\n"))
        #expect(decodedPlain.contains("Subject: =?UTF-8?B?"))
        #expect(decodedPlain.contains("In-Reply-To: <msg1@example.com>\r\n"))
        #expect(decodedPlain.contains("References: <root@example.com> <msg1@example.com>\r\n"))
        #expect(!decodedPlain.contains("not-a-valid-id"))
        #expect(decodedPlain.contains("Content-Transfer-Encoding: quoted-printable\r\n"))
        #expect(decodedPlain.contains("=3D"))
        #expect(decodedPlain.contains("=20"))

        // Multipart message with ASCII and Unicode attachment filenames.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mime-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("report.pdf")
        let unicodeURL = dir.appendingPathComponent("résumé.ics")
        try Data("%PDF-1.4".utf8).write(to: pdfURL)
        try Data("BEGIN:VCALENDAR".utf8).write(to: unicodeURL)

        let rawMulti = try GmailMIMEBuilder.buildRaw(
            from: "ethan@gmail.com",
            to: ["maren@example.com"],
            subject: "Attachments",
            body: "See attached.",
            attachments: [pdfURL, unicodeURL]
        )
        let decodedMulti = try #require(GmailAPIProvider.decodeBase64URL(rawMulti).flatMap { String(data: $0, encoding: .utf8) })
        #expect(decodedMulti.contains("Content-Type: multipart/mixed; boundary=\"=_woozy_gmail_"))
        #expect(decodedMulti.contains("Content-Type: application/pdf; name=\"report.pdf\""))
        #expect(decodedMulti.contains("Content-Disposition: attachment; filename=\"report.pdf\""))
        #expect(decodedMulti.contains("filename*=utf-8''r%C3%A9sum%C3%A9.ics"))

        // Deterministic portable MIME lookup (used on Windows where UniformTypeIdentifiers is unavailable).
        #expect(GmailMIMEBuilder.portableMIMEType(forExtension: "PDF") == "application/pdf")
        #expect(GmailMIMEBuilder.portableMIMEType(forExtension: ".ics") == "text/calendar")
        #expect(GmailMIMEBuilder.portableMIMEType(forExtension: "docx") == "application/vnd.openxmlformats-officedocument.wordprocessingml.document")
        #expect(GmailMIMEBuilder.portableMIMEType(forExtension: "png") == "image/png")
        #expect(GmailMIMEBuilder.portableMIMEType(forExtension: "unknownext") == "application/octet-stream")
        #expect(GmailMIMEBuilder.portableMIMEType(forExtension: "") == "application/octet-stream")
    }
}
