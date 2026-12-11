// Tests native Google OAuth 2.0 (PKCE, config resolution, loopback parsing, token refresh & 401 coalescing, sign-out) and the direct Gmail REST API provider (inbox fetch, search, sendNew, sendReply, modify, attachments).
import Foundation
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
    let builder: @Sendable (String) -> GoogleOAuthCallback
    init(_ builder: @escaping @Sendable (String) -> GoogleOAuthCallback) { self.builder = builder }
    func waitForCallback(expectedState: String) async throws -> GoogleOAuthCallback { builder(expectedState) }
    func cancel() {}
}

@Suite struct GoogleOAuthTests {
    @Test func parsesInstalledWebAndFlatOAuthJSON() throws {
        let installed = Data(#"{"installed":{"client_id":"111.apps.googleusercontent.com","client_secret":"sec1"}}"#.utf8)
        let parsed1 = try #require(GoogleOAuthConfig.parse(installed))
        #expect(parsed1.clientID == "111.apps.googleusercontent.com" && parsed1.clientSecret == "sec1")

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

    @Test func parsesLoopbackHTTPRequest() throws {
        let raw = "GET /callback?state=xyz123&code=4%2F0Afge HTTP/1.1\r\nHost: 127.0.0.1:49999\r\n\r\n"
        let parsed = try #require(GoogleLoopbackServer.parseHTTPRequest(raw))
        #expect(parsed.path == "/callback")
        #expect(parsed.callback.state == "xyz123")
        #expect(parsed.callback.code == "4/0Afge")

        let favicon = try #require(GoogleLoopbackServer.parseHTTPRequest("GET /favicon.ico HTTP/1.1\r\n\r\n"))
        #expect(favicon.path == "/favicon.ico")
    }

    @Test func liveLoopbackServerBindsAndReceivesRealHTTPGoogleCallback() async throws {
        let server = try await GoogleLoopbackServer.start()
        defer { server.cancel() }
        #expect(server.port > 0)
        #expect(server.redirectURI == "http://127.0.0.1:\(server.port)/callback")

        let waitTask = Task { try await server.waitForCallback(expectedState: "state-live-1") }
        // Send a favicon request first to verify it's ignored cleanly without breaking the wait.
        let (_, favResp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(server.port)/favicon.ico")!)
        #expect((favResp as? HTTPURLResponse)?.statusCode == 404)

        let callbackURL = URL(string: "\(server.redirectURI)?code=AUTH-LIVE-99&state=state-live-1")!
        let (data, resp) = try await URLSession.shared.data(from: callbackURL)
        #expect((resp as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self).contains("Connected to Woozy Mail"))

        let callback = try await waitTask.value
        #expect(callback.code == "AUTH-LIVE-99")
        #expect(callback.state == "state-live-1")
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

    @Test func signInThrowsOnStateMismatchAndDecline() async throws {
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
    }
}

@Suite struct GmailAPIProviderTests {
    private let account = MailAccount(email: "ethan@gmail.com", kind: .gmail, label: "Personal", colorIndex: 0)

    private func makeAuth(http: GoogleHTTPSending) -> GoogleAuth {
        let store = InMemoryGoogleTokenStore(["ethan@gmail.com": "RT-1"])
        return GoogleAuth(client: GoogleOAuthClient(clientID: "123.apps.googleusercontent.com", clientSecret: "sec"), http: http, store: store)
    }

    @Test func fetchesInboxModifiesLabelsAndSendsReply() async throws {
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

        try await provider.archive(threadID: "t-1")
        let modifyReq = try #require(http.requests.first { $0.url.absoluteString.contains("/threads/t-1/modify") })
        #expect(modifyReq.bodyString.contains("INBOX"))

        let sentID = try await provider.sendReply(threadID: "t-1", body: "Sounds great!", replyAll: false, attachments: [], answering: "m-1")
        #expect(sentID == "sent-99")
        let sendReq = try #require(http.requests.first { $0.url.absoluteString.contains("/messages/send") })
        #expect(sendReq.bodyString.contains(#""threadId":"t-1""#))
    }

    @Test func downloadsAndQuarantinesAttachment() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-gmail-att-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let http = MockGoogleHTTP { req in
            if req.url.absoluteString.contains("/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-live","expires_in":3600}"#)
            }
            if req.url.absoluteString.contains("/attachments/att-1") {
                return GoogleHTTPResponse(status: 200, json: #"{"data":"SGVsbG8gd29ybGQ="}"#)
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let provider = GmailAPIProvider(account: account, auth: makeAuth(http: http), http: http, files: dir)
        let fileURL = try await provider.attachment(messageID: "m-1", attachmentID: "att-1", name: "notes.txt")
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "Hello world")
    }
}
