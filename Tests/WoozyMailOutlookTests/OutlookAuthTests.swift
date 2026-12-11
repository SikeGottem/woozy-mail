// Checks the Outlook device-code sign-in state machine, token refresh and error wording, all against fake Microsoft responses.
import Foundation
import Testing
@testable import WoozyMailOutlook

private let deviceCode = HTTPResponse(status: 200, json: """
{"device_code":"DEV-123","user_code":"F3K9QX2LM","verification_uri":"https://microsoft.com/devicelogin","expires_in":900,"interval":5,
 "message":"To sign in, use a web browser to open the page https://microsoft.com/devicelogin and enter the code F3K9QX2LM to authenticate."}
""")
private let pending = HTTPResponse(status: 400, json: #"{"error":"authorization_pending","error_description":"AADSTS70016: OAuth 2.0 device flow error. Authorization is pending.","error_codes":[70016]}"#)
private let slowDown = HTTPResponse(status: 400, json: #"{"error":"slow_down"}"#)
private let tokens = HTTPResponse(status: 200, json: #"{"token_type":"Bearer","access_token":"AT-1","refresh_token":"RT-1","expires_in":3600}"#)
private let me = HTTPResponse(status: 200, json: #"{"mail":"Z1234567@ad.northfield.example","userPrincipalName":"z1234567@ad.northfield.example","proxyAddresses":["SMTP:z1234567@ad.northfield.example","smtp:alias@student.northfield.example","X500:/o=whatever"]}"#)

@Test func startSignInShowsTheCode() async throws {
    let http = FakeHTTP(), clock = FakeClock()
    http.on("POST", "/organizations/oauth2/v2.0/devicecode", deviceCode)
    let auth = makeAuth(http, clock: clock)
    let prompt = try await auth.startSignIn()
    #expect(prompt.userCode == "F3K9QX2LM")
    #expect(prompt.verificationURL.absoluteString == "https://microsoft.com/devicelogin")
    #expect(prompt.expiresAt == clock.now.addingTimeInterval(900))
    #expect(prompt.interval == 5)
    let form = http.requests[0].form
    #expect(form["client_id"] == "test-client")
    #expect(form["scope"] == "offline_access Mail.ReadWrite Mail.Send User.Read")
    #expect(http.requests[0].headers["Content-Type"] == "application/x-www-form-urlencoded")
}

@Test func finishSignInWaitsThroughPendingAndSlowDown() async throws {
    let http = FakeHTTP(), clock = FakeClock(), store = InMemoryTokenStore()
    http.on("POST", "/devicecode", deviceCode)
    http.on("POST", "/oauth2/v2.0/token", pending, slowDown, pending, tokens)
    http.on("GET", "/me?$select=", me)
    let auth = makeAuth(http, clock: clock, store: store)
    let email = try await auth.finishSignIn(try await auth.startSignIn())

    #expect(email == "z1234567@ad.northfield.example")
    // 5 s, pending; 5 s, slow_down adds 5; 10 s, pending; 10 s, tokens.
    #expect(clock.sleeps == [5, 5, 10, 10])
    #expect(try store.refreshToken(for: email) == "RT-1")
    let poll = http.requests(matching: "/token")[0].form
    #expect(poll["grant_type"] == "urn:ietf:params:oauth:grant-type:device_code")
    #expect(poll["device_code"] == "DEV-123")
    #expect(http.requests(matching: "/me?")[0].headers["Authorization"] == "Bearer AT-1")

    // The fresh access token is served from memory, with no more calls.
    let before = http.requests.count
    #expect(try await auth.accessToken(for: email) == "AT-1")
    #expect(http.requests.count == before)
    #expect(await auth.isSignedIn("Z1234567@AD.NORTHFIELD.EXAMPLE"))
    #expect(await auth.addresses(for: email).contains("alias@student.northfield.example"))
}

@Test func finishSignInStopsOnExpiredToken() async throws {
    let http = FakeHTTP(), clock = FakeClock()
    http.on("POST", "/devicecode", deviceCode)
    http.on("POST", "/token", pending, HTTPResponse(status: 400, json: #"{"error":"expired_token","error_description":"AADSTS70019: Verification code expired."}"#))
    let auth = makeAuth(http, clock: clock)
    let prompt = try await auth.startSignIn()
    await #expect(throws: OutlookAuthError.codeExpired) { try await auth.finishSignIn(prompt) }
}

@Test func finishSignInStopsWhenTheCodeRunsOutLocally() async throws {
    let http = FakeHTTP(), clock = FakeClock()
    http.on("POST", "/devicecode", HTTPResponse(status: 200, json: #"{"device_code":"D","user_code":"U","verification_uri":"https://microsoft.com/devicelogin","expires_in":12,"interval":5}"#))
    http.on("POST", "/token", pending)
    let auth = makeAuth(http, clock: clock)
    let prompt = try await auth.startSignIn()
    await #expect(throws: OutlookAuthError.codeExpired) { try await auth.finishSignIn(prompt) }
    #expect(clock.sleeps == [5, 5, 5])
    #expect(http.requests(matching: "/token").count == 3)
}

@Test func finishSignInRejectsAnotherAccount() async throws {
    let http = FakeHTTP(), clock = FakeClock(), store = InMemoryTokenStore()
    http.on("POST", "/devicecode", deviceCode)
    http.on("POST", "/token", tokens)
    http.on("GET", "/me?$select=", me)
    let auth = makeAuth(http, clock: clock, store: store)
    let prompt = try await auth.startSignIn()
    await #expect(throws: OutlookAuthError.wrongAccount(expected: "someone@else.com", actual: "z1234567@ad.northfield.example")) {
        try await auth.finishSignIn(prompt, expecting: "someone@else.com")
    }
    #expect(try store.refreshToken(for: "z1234567@ad.northfield.example") == nil)

    // An alias counts as the same mailbox, and the token is stored under the address asked for.
    let email = try await auth.finishSignIn(try await auth.startSignIn(), expecting: "Alias@student.northfield.example")
    #expect(email == "alias@student.northfield.example")
    #expect(try store.refreshToken(for: "alias@student.northfield.example") == "RT-1")
}

@Test func universityBlocksBecomePlainErrors() async throws {
    let http = FakeHTTP(), clock = FakeClock()
    http.on("POST", "/devicecode", deviceCode)
    http.on("POST", "/token", HTTPResponse(status: 400, json: """
    {"error":"invalid_grant","error_description":"AADSTS65001: The user or administrator has not consented to use the application with ID 'x'.\\r\\nTrace ID: abc","error_codes":[65001]}
    """))
    let auth = makeAuth(http, clock: clock)
    let prompt = try await auth.startSignIn()
    do {
        _ = try await auth.finishSignIn(prompt)
        Issue.record("sign-in should fail")
    } catch let error as OutlookAuthError {
        guard case .needsAdminApproval(let detail) = error else { Issue.record("got \(error)"); return }
        #expect(detail.hasPrefix("AADSTS65001"))
        #expect(!detail.contains("Trace ID"))
        #expect(error.localizedDescription.contains("Your organisation has to approve"))
    }

    let publicOff = OutlookAuth.error(from: HTTPResponse(status: 401, json: #"{"error":"invalid_client","error_description":"AADSTS7000218: The request body must contain the following parameter: 'client_assertion' or 'client_secret'."}"#), email: nil)
    #expect(publicOff.localizedDescription.contains("Allow public client flows"))
    let policy = OutlookAuth.error(from: HTTPResponse(status: 400, json: #"{"error":"invalid_grant","error_description":"AADSTS53003: Access has been blocked by Conditional Access policies."}"#), email: "a@b.c")
    #expect(policy == .blockedByPolicy(detail: "AADSTS53003: Access has been blocked by Conditional Access policies."))
}

@Test func accessTokenRefreshesNearExpiryAndKeepsTheRotatedToken() async throws {
    let http = FakeHTTP(), clock = FakeClock(), store = InMemoryTokenStore(["me@northfield.example": "RT-OLD"])
    http.on("POST", "/token",
            HTTPResponse(status: 200, json: #"{"access_token":"AT-A","refresh_token":"RT-NEW","expires_in":3600}"#),
            HTTPResponse(status: 200, json: #"{"access_token":"AT-B","expires_in":3600}"#))
    let auth = makeAuth(http, clock: clock, store: store)

    #expect(try await auth.accessToken(for: "Me@Northfield.example") == "AT-A")
    let first = http.requests(matching: "/token")[0].form
    #expect(first["grant_type"] == "refresh_token")
    #expect(first["refresh_token"] == "RT-OLD")
    #expect(first["scope"] == OutlookAuth.scopes)
    #expect(try store.refreshToken(for: "me@northfield.example") == "RT-NEW")

    clock.advance(3000)  // 10 minutes left: still fine.
    #expect(try await auth.accessToken(for: "me@northfield.example") == "AT-A")
    #expect(http.requests(matching: "/token").count == 1)

    clock.advance(400)   // Under 5 minutes left: refresh with the rotated token.
    #expect(try await auth.accessToken(for: "me@northfield.example") == "AT-B")
    #expect(http.requests(matching: "/token")[1].form["refresh_token"] == "RT-NEW")
    #expect(try store.refreshToken(for: "me@northfield.example") == "RT-NEW")

    #expect(try await auth.accessToken(for: "me@northfield.example", forceRefresh: true) == "AT-B")
    #expect(http.requests(matching: "/token").count == 3)
}

@Test func revokedOrMissingRefreshTokenMeansSignInAgain() async throws {
    let http = FakeHTTP(), clock = FakeClock(), store = InMemoryTokenStore(["me@northfield.example": "RT"])
    http.on("POST", "/token", HTTPResponse(status: 400, json: #"{"error":"invalid_grant","error_description":"AADSTS700082: The refresh token has expired due to inactivity."}"#))
    let auth = makeAuth(http, clock: clock, store: store)
    await #expect(throws: OutlookAuthError.notSignedIn(email: "me@northfield.example")) { try await auth.accessToken(for: "me@northfield.example") }
    await #expect(throws: OutlookAuthError.notSignedIn(email: "nobody@northfield.example")) { try await auth.accessToken(for: "nobody@northfield.example") }
    #expect(http.requests.count == 1)

    try await auth.signOut("me@northfield.example")
    #expect(try store.refreshToken(for: "me@northfield.example") == nil)
    #expect(await !auth.isSignedIn("me@northfield.example"))
}

@Test func aadstsCodesAreFoundInText() {
    #expect(OutlookAuth.aadstsCodes(in: "AADSTS90094: x. AADSTS65001: y") == [90094, 65001])
    #expect(OutlookAuth.aadstsCodes(in: "nothing here").isEmpty)
}

/// Touches the real login keychain, so it only runs with WOOZY_MAIL_KEYCHAIN_TEST=1, under a test-only service name, and cleans up.
@Test(.enabled(if: ProcessInfo.processInfo.environment["WOOZY_MAIL_KEYCHAIN_TEST"] == "1"))
func keychainStoreRoundTrip() throws {
    let store = PlatformTokenStore(service: "com.woozy.mail.outlook.tests")
    let email = "keychain-test-\(UUID().uuidString)@example.com"
    defer { try? store.removeRefreshToken(for: email) }
    #expect(try store.refreshToken(for: email) == nil)
    try store.setRefreshToken("first", for: email)
    try store.setRefreshToken("second", for: email.uppercased())  // duplicate item: updated, not added twice
    #expect(try store.refreshToken(for: email) == "second")
    try store.removeRefreshToken(for: email)
    #expect(try store.refreshToken(for: email) == nil)
    try store.removeRefreshToken(for: email)  // removing nothing is fine
}
