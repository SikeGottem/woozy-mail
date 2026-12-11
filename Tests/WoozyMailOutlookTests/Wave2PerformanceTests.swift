// Tests for Wave 2C Outlook performance and concurrency fixes: uniqueBody 400 memoization, inbox conversation caching, concurrent 401 coalescing, signOut race protection, and OutlookBodyCleaner single-pass parity.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailOutlook

private let testAccount = MailAccount(email: "z1234567@ad.northfield.example", kind: .outlook, label: "Northfield", colorIndex: 2)
private let testProfile = HTTPResponse(status: 200, json: #"{"mail":"z1234567@ad.northfield.example","userPrincipalName":"z1234567@ad.northfield.example","proxyAddresses":["SMTP:z1234567@ad.northfield.example"]}"#)

private func msgJSON(_ id: String, conv: String, subject: String, at date: String, body: String,
                     read: Bool = true, changeKey: String = "ck-1") -> String {
    """
    {"id":"\(id)","conversationId":"\(conv)","changeKey":"\(changeKey)","lastModifiedDateTime":"\(date)",
     "subject":"\(subject)","from":{"emailAddress":{"name":"Priya","address":"tutor@northfield.example"}},
     "toRecipients":[{"emailAddress":{"name":"Alex","address":"z1234567@ad.northfield.example"}}],"ccRecipients":[],
     "receivedDateTime":"\(date)","sentDateTime":"\(date)","bodyPreview":"\(body)",
     "body":{"contentType":"text","content":"\(body)"},"isRead":\(read),"isDraft":false,
     "inferenceClassification":"focused","webLink":"https://outlook.office365.com/owa/?ItemID=\(id)","parentFolderId":"INBOX"}
    """
}

private func pageJSON(_ items: [String]) -> HTTPResponse {
    HTTPResponse(status: 200, json: #"{"value":[\#(items.joined(separator: ","))]}"#)
}

/// An HTTP test double that can pause a specific request on a continuation so tests can interleave concurrent calls or `signOut`.
private final class ControlledHTTP: HTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [HTTPRequest] = []
    private let handler: @Sendable (HTTPRequest, Int) async throws -> HTTPResponse

    init(_ handler: @escaping @Sendable (HTTPRequest, Int) async throws -> HTTPResponse) {
        self.handler = handler
    }

    var requests: [HTTPRequest] { lock.withLock { log } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let count = lock.withLock {
            log.append(request)
            return log.count
        }
        return try await handler(request, count)
    }
}

@Test func uniqueBody400RejectionIsMemoizedAcrossRequests() async throws {
    let http = FakeHTTP()
    let clock = FakeClock()
    let store = InMemoryTokenStore([testAccount.email: "RT"])
    http.on("POST", "/token", HTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#))
    http.on("GET", "/v1.0/me?$select=", testProfile)
    http.on("GET", "uniqueBody", HTTPResponse(status: 400, json: #"{"error":{"code":"ErrorInvalidProperty","message":"uniqueBody not allowed"}}"#))
    http.on("GET", "conversationId eq 'CONV-A'", pageJSON([msgJSON("m1", conv: "CONV-A", subject: "One", at: "2026-11-24T01:00:00Z", body: "Hello")]))
    http.on("GET", "conversationId eq 'CONV-B'", pageJSON([msgJSON("m2", conv: "CONV-B", subject: "Two", at: "2026-11-25T01:00:00Z", body: "World")]))

    let auth = makeAuth(http, clock: clock, store: store)
    let provider = OutlookGraphProvider(account: testAccount, auth: auth, http: http, now: { clock.now }, sleep: { clock.sleep($0) })

    // First conversation hits 400 with uniqueBody once and falls back without it.
    let a = try await provider.fetchThread(id: "CONV-A")
    #expect(a.messages.map(\.id) == ["m1"])
    #expect(http.requests(matching: "conversationId eq 'CONV-A'").count == 2)

    // Second conversation omits uniqueBody upfront: 1 request, zero 400 retries.
    let b = try await provider.fetchThread(id: "CONV-B")
    #expect(b.messages.map(\.id) == ["m2"])
    let bCalls = http.requests(matching: "conversationId eq 'CONV-B'")
    #expect(bCalls.count == 1)
    #expect(!bCalls[0].url.absoluteString.contains("uniqueBody"))
}

@Test func fetchInboxCachesUnchangedConversationsAndRefreshesChangedOrMutatedOnes() async throws {
    let http = FakeHTTP()
    let clock = FakeClock()
    let store = InMemoryTokenStore([testAccount.email: "RT"])
    http.on("POST", "/token", HTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#))
    http.on("GET", "/v1.0/me?$select=", testProfile)

    let m1Unread = msgJSON("m1", conv: "CONV-A", subject: "Alpha", at: "2026-11-24T01:00:00Z", body: "First", read: false, changeKey: "ck-1")
    let m1Read = msgJSON("m1", conv: "CONV-A", subject: "Alpha", at: "2026-11-24T01:00:00Z", body: "First", read: true, changeKey: "ck-2")
    let m2 = msgJSON("m2", conv: "CONV-B", subject: "Beta", at: "2026-11-25T01:00:00Z", body: "Second", read: false, changeKey: "ck-b1")

    // Poll 1: initial inbox; Poll 2: identical; Poll 3: CONV-A changed (read + changeKey); Poll 4: after markRead(CONV-B)
    http.on("GET", "/me/mailFolders/inbox/messages?$select=",
            pageJSON([m2, m1Unread]),
            pageJSON([m2, m1Unread]),
            pageJSON([m2, m1Read]),
            pageJSON([m2, m1Read]))
    http.on("GET", "conversationId eq 'CONV-A'", pageJSON([m1Unread]), pageJSON([m1Read]))
    http.on("GET", "conversationId eq 'CONV-B'", pageJSON([m2]))
    http.on("PATCH", "/me/messages/m2", HTTPResponse(status: 200, json: "{}"))

    let auth = makeAuth(http, clock: clock, store: store)
    let provider = OutlookGraphProvider(account: testAccount, auth: auth, http: http, now: { clock.now }, sleep: { clock.sleep($0) })

    // Poll 1: fetches both conversations.
    let first = try await provider.fetchInbox(limit: 10)
    #expect(first.map(\.id) == ["CONV-B", "CONV-A"])
    #expect(http.requests(matching: "conversationId eq 'CONV-A'").count == 1)
    #expect(http.requests(matching: "conversationId eq 'CONV-B'").count == 1)
    // Inbox listing asks only for lightweight metadata, never body/uniqueBody.
    let listURL = try #require(http.requests(matching: "/me/mailFolders/inbox/messages?$select=").first?.url.absoluteString)
    #expect(!listURL.contains("uniqueBody"))
    #expect(!listURL.contains("bodyPreview"))

    // Poll 2 (30s later, unchanged): zero conversation fetches!
    clock.advance(30)
    let second = try await provider.fetchInbox(limit: 10)
    #expect(second == first)
    #expect(http.requests(matching: "conversationId eq 'CONV-A'").count == 1)
    #expect(http.requests(matching: "conversationId eq 'CONV-B'").count == 1)

    // Poll 3: CONV-A's fingerprint changed -> only CONV-A is re-fetched; CONV-B stays cached.
    clock.advance(30)
    let third = try await provider.fetchInbox(limit: 10)
    #expect(third.first(where: { $0.id == "CONV-A" })?.isUnread == false)
    #expect(http.requests(matching: "conversationId eq 'CONV-A'").count == 2)
    #expect(http.requests(matching: "conversationId eq 'CONV-B'").count == 1)

    // Explicit mutation invalidates CONV-B's cached thread so the next poll refreshes it.
    try await provider.markRead(threadID: "CONV-B")
    let beforePoll4 = http.requests(matching: "conversationId eq 'CONV-B'").count
    _ = try await provider.fetchInbox(limit: 10)
    #expect(http.requests(matching: "conversationId eq 'CONV-B'").count == beforePoll4 + 1)
    #expect(http.requests(matching: "conversationId eq 'CONV-A'").count == 2)
}

@Test func concurrent401sCoalesceOntoOneRefresh() async throws {
    let clock = FakeClock()
    let store = InMemoryTokenStore([testAccount.email: "RT-1"])
    let gate = AsyncGate()

    let http = ControlledHTTP { request, count in
        if count == 1 {
            return HTTPResponse(status: 200, json: #"{"access_token":"AT-1","refresh_token":"RT-2","expires_in":3600}"#)
        }
        // Second token call (the 401 refresh): wait until released so concurrent callers overlap.
        await gate.wait()
        return HTTPResponse(status: 200, json: #"{"access_token":"AT-2","refresh_token":"RT-3","expires_in":3600}"#)
    }

    let auth = OutlookAuth(clientID: "test-client", tenant: "organizations", http: http, store: store,
                           now: { clock.now }, sleep: { clock.sleep($0) })

    // Prime cache with AT-1.
    let initial = try await auth.accessToken(for: testAccount.email)
    #expect(initial == "AT-1")
    #expect(http.requests.count == 1)

    // Three concurrent workers fail with 401 on AT-1 and request refresh with failedToken: "AT-1".
    async let r1 = auth.accessToken(for: testAccount.email, failedToken: "AT-1")
    async let r2 = auth.accessToken(for: testAccount.email, failedToken: "AT-1")
    async let r3 = auth.accessToken(for: testAccount.email, failedToken: "AT-1")
    try await Task.sleep(nanoseconds: 20_000_000)
    await gate.open()
    let results = try await [r1, r2, r3]
    #expect(results == ["AT-2", "AT-2", "AT-2"])

    // A fourth worker arriving right after the refresh finished with the same stale failedToken: "AT-1" gets cached AT-2 without refreshing again!
    let r4 = try await auth.accessToken(for: testAccount.email, failedToken: "AT-1")
    #expect(r4 == "AT-2")
    #expect(http.requests.count == 2, "all four 401 callers must coalesce onto one refresh")
}

@Test func signOutDuringInFlightRefreshNeverResurrectsToken() async throws {
    let clock = FakeClock()
    let store = InMemoryTokenStore([testAccount.email: "RT-OLD"])
    let started = AsyncGate()
    let finish = AsyncGate()

    let http = ControlledHTTP { _, _ in
        await started.open()
        await finish.wait()
        return HTTPResponse(status: 200, json: #"{"access_token":"AT-ZOMBIE","refresh_token":"RT-ZOMBIE","expires_in":3600}"#)
    }

    let auth = OutlookAuth(clientID: "test-client", tenant: "organizations", http: http, store: store,
                           now: { clock.now }, sleep: { clock.sleep($0) })

    let refreshTask = Task { try await auth.accessToken(for: testAccount.email) }
    await started.wait()

    // User signs out while the /token request is still in flight.
    try await auth.signOut(testAccount.email)
    await finish.open()

    await #expect(throws: OutlookAuthError.notSignedIn(email: testAccount.email)) {
        _ = try await refreshTask.value
    }
    #expect(try store.refreshToken(for: testAccount.email) == nil, "rotated token must never be written back after signOut")
    #expect(await !auth.isSignedIn(testAccount.email))
}

@Test func outlookBodyCleanerCleanAndQuotedAndEntities() {
    let unquoted = "Hi Alex &amp; team &mdash; see &#39;notes&#x27; and &amp;nbsp; &unknown; & end."
    let (uBody, uQuoted) = OutlookBodyCleaner.cleanAndQuoted(unquoted, isHTML: false)
    #expect(uQuoted == nil)
    #expect(uBody == OutlookBodyCleaner.clean(unquoted, isHTML: false))
    #expect(OutlookBodyCleaner.decodeEntities(unquoted) == "Hi Alex & team — see 'notes' and &nbsp; &unknown; & end.")

    let reply = "Sounds good.\n\nOn Tue, 24 Nov 2026 at 2:00 pm, Alex Chen wrote:\n> Can we meet Friday?"
    let (rBody, rQuoted) = OutlookBodyCleaner.cleanAndQuoted(reply, isHTML: false)
    #expect(rBody == "Sounds good.")
    #expect(rQuoted?.contains("Can we meet Friday?") == true)
    #expect(rQuoted == OutlookBodyCleaner.quoted(reply, isHTML: false))
}

private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let list = waiters
        waiters = []
        for w in list { w.resume() }
    }
}
