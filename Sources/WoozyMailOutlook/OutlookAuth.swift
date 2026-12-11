// Signs in to Microsoft 365 with the OAuth device-code flow, keeps refresh tokens in the Keychain and hands out fresh Graph access tokens.
import Foundation
import WoozyMailCore

// MARK: - Setup (nothing here has been tested against a real Microsoft tenant yet: no app registration exists)
//
// Outlook needs a Microsoft app registration once. It is a public client: no secret, no redirect server, nothing to host.
//
// 1. Open https://entra.microsoft.com and sign in with an account in an Entra tenant you control. (A work or university account almost
//    certainly cannot register apps in its own tenant. Which personal accounts can create a tenant or register apps has changed
//    over time; this note has not checked the current rule.)
// 2. App registrations > New registration.
//    - Name: Woozy Mail
//    - Supported account types: "Accounts in any organizational directory (Multitenant)". The organisation is a different tenant from
//      yours, so a single-tenant app fails with AADSTS50020 or AADSTS50194.
//    - Redirect URI: leave empty. The device-code flow does not use one. (If the portal insists, add platform "Mobile and
//      desktop applications" with https://login.microsoftonline.com/common/oauth2/nativeclient.)
// 3. Authentication > Advanced settings > "Allow public client flows": Yes. Save. Without it sign-in fails with AADSTS7000218.
// 4. API permissions > Add a permission > Microsoft Graph > Delegated permissions: offline_access, Mail.ReadWrite, Mail.Send,
//    User.Read. Do not add application permissions. No client secret or certificate is needed.
// 5. Copy "Application (client) ID" from Overview into ~/.woozy-mail/accounts.json (or $WOOZY_MAIL_HOME/accounts.json):
//        {"outlook": {"clientID": "<the id>", "tenant": "organizations", "accounts": [{"email": "z1234567@ad.northfield.example", "label": "Work"}]}}
//    "tenant" may also be "northfield.example" or the tenant's GUID.
// 6. In the app, sign in: it shows a code and https://microsoft.com/devicelogin; enter the code there and sign in as the work
//    account. Use the email the app reports after sign-in in accounts.json, so the keychain entry matches.
//
// What a university tenant may do (and what the error looks like):
// - "Need admin approval" page in the browser, AADSTS65001 or AADSTS90094: the tenant does not let students consent to
//   third-party apps (often only apps from verified publishers are allowed). Only the organisation's IT can approve it. Fallback: forward
//   that mail to Gmail.
// - AADSTS53003 (or 53000 / 530003): a Conditional Access policy blocked the sign-in. Some tenants block the device-code flow
//   itself, or demand a managed device. Nothing in this app can get around that.
// - AADSTS7000218: "Allow public client flows" is off (step 3).
// - AADSTS700016: wrong client id, or the app is not multitenant (step 2).
//
// Tokens: the refresh token is stored in the login keychain (generic password, service "com.woozy.mail.outlook", account = the
// email). Access tokens are kept in memory only. Neither is ever written to a file or a log.

/// What the user needs to finish signing in on another screen.
public struct DeviceCodePrompt: Hashable, Sendable {
    /// The short code typed at `verificationURL`, e.g. "F3K9QX2LM".
    public let userCode: String
    public let verificationURL: URL
    /// Microsoft's own one-line instruction.
    public let message: String
    public let expiresAt: Date
    let deviceCode: String
    /// Seconds between polls of the token endpoint.
    let interval: TimeInterval

    init(userCode: String, verificationURL: URL, message: String, expiresAt: Date, deviceCode: String, interval: TimeInterval) {
        self.userCode = userCode; self.verificationURL = verificationURL; self.message = message
        self.expiresAt = expiresAt; self.deviceCode = deviceCode; self.interval = interval
    }
}

public enum OutlookAuthError: Error, LocalizedError, Hashable, Sendable {
    /// No refresh token, or Microsoft no longer accepts it. Sign in again.
    case notSignedIn(email: String)
    case codeExpired
    case declined
    /// The tenant needs an admin to approve the app (AADSTS65001 / 90094).
    case needsAdminApproval(detail: String)
    /// Conditional Access said no (AADSTS53003 and friends).
    case blockedByPolicy(detail: String)
    /// The app registration is set up wrong; the text says which setting.
    case appSetup(String)
    /// Someone signed in with a different account than the one asked for.
    case wrongAccount(expected: String, actual: String)
    case microsoft(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn(let email): return "Outlook is signed out for \(email). Sign in again."
        case .codeExpired: return "The sign-in code expired. Start again for a new one."
        case .declined: return "Sign-in was declined."
        case .needsAdminApproval(let detail):
            return "Your organisation has to approve Woozy Mail before it can read this mailbox. Only its IT can do that. (\(detail))"
        case .blockedByPolicy(let detail):
            #if os(Windows)
            return "Your organisation's sign-in rules blocked this. It may not allow code sign-in on this PC. (\(detail))"
            #else
            return "Your organisation's sign-in rules blocked this. It may not allow code sign-in on this Mac. (\(detail))"
            #endif
        case .appSetup(let text): return text
        case .wrongAccount(let expected, let actual): return "You signed in as \(actual), not \(expected)."
        case .microsoft(let text): return "Microsoft said: \(text)"
        }
    }
}

/// Device-code sign-in and token upkeep for one Microsoft app registration. One instance can hold several mailboxes.
public actor OutlookAuth {
    public static let scopes = "offline_access Mail.ReadWrite Mail.Send User.Read"
    /// Refresh when the access token has less than this left.
    static let refreshMargin: TimeInterval = 5 * 60

    public nonisolated let clientID: String
    public nonisolated let tenant: String
    private let http: HTTPSending
    private let store: TokenStore
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    private struct CachedToken { var value: String; var expiresAt: Date }
    private var cache: [String: CachedToken] = [:]
    private var refreshing: [String: Task<String, Error>] = [:]
    private var knownAddresses: [String: Set<String>] = [:]
    /// Incremented on `signOut` so an in-flight token refresh can never write a rotated token back after sign-out.
    private var signOutGeneration: [String: Int] = [:]
    /// Refresh tokens Microsoft already rejected with `invalid_grant`, avoiding 120/hr token-endpoint hammering across polls.
    private var revokedRefreshToken: [String: String] = [:]

    public init(clientID: String, tenant: String = "organizations") {
        self.init(clientID: clientID, tenant: tenant, http: URLSessionHTTP(), store: PlatformTokenStore())
    }

    /// The seams: tests pass a fake HTTP sender, an in-memory store, a fake clock and a sleep that only advances it.
    public init(clientID: String, tenant: String = "organizations", http: HTTPSending, store: TokenStore,
                now: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64(max(0, $0) * 1_000_000_000)) }) {
        self.clientID = clientID
        self.tenant = tenant.isEmpty ? "organizations" : tenant
        self.http = http
        self.store = store
        self.now = now
        self.sleep = sleep
    }

    private var authority: String { "https://login.microsoftonline.com/\(URLBuilder.encode(tenant))/oauth2/v2.0" }

    // MARK: Sign-in

    /// Asks Microsoft for a code to show the user. Call `finishSignIn` next; it waits while they enter it.
    public func startSignIn() async throws -> DeviceCodePrompt {
        let response = try await http.send(HTTPRequest(
            method: "POST", url: URL(string: authority + "/devicecode")!,
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"],
            body: URLBuilder.form([("client_id", clientID), ("scope", Self.scopes)])
        ))
        guard response.isSuccess else { throw Self.error(from: response, email: nil) }
        guard let body = try? JSONDecoder().decode(DeviceCodeBody.self, from: response.body),
              let url = URL(string: body.verification_uri) else {
            throw OutlookAuthError.microsoft("an unreadable sign-in code.")
        }
        return DeviceCodePrompt(
            userCode: body.user_code, verificationURL: url,
            message: body.message ?? "Go to \(body.verification_uri) and enter \(body.user_code).",
            expiresAt: now().addingTimeInterval(TimeInterval(body.expires_in ?? 900)),
            deviceCode: body.device_code, interval: TimeInterval(max(1, body.interval ?? 5))
        )
    }

    /// Polls until the user has entered the code, then stores the refresh token and returns the signed-in email, lowercased.
    /// With `expecting`, the token is stored under that address and a sign-in as anyone else fails with `.wrongAccount`.
    /// Honours `interval`, `authorization_pending`, `slow_down` (+5 s) and expiry. Cancel the task to stop waiting.
    public func finishSignIn(_ prompt: DeviceCodePrompt, expecting email: String? = nil) async throws -> String {
        var interval = prompt.interval
        var tokens: TokenBody?
        while tokens == nil {
            try Task.checkCancellation()
            if now() >= prompt.expiresAt { throw OutlookAuthError.codeExpired }
            try await sleep(interval)
            try Task.checkCancellation()
            let response = try await http.send(tokenRequest([
                ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
                ("client_id", clientID),
                ("device_code", prompt.deviceCode),
            ]))
            if response.isSuccess {
                guard let body = try? JSONDecoder().decode(TokenBody.self, from: response.body) else {
                    throw OutlookAuthError.microsoft("an unreadable token.")
                }
                tokens = body
                break
            }
            let failure = try? JSONDecoder().decode(TokenErrorBody.self, from: response.body)
            switch failure?.error {
            case "authorization_pending": continue
            case "slow_down": interval += 5
            default: throw Self.error(from: response, email: nil)
            }
        }
        guard let tokens else { throw OutlookAuthError.codeExpired }
        guard let refresh = tokens.refresh_token, !refresh.isEmpty else {
            throw OutlookAuthError.appSetup("Microsoft gave no refresh token. Check the app has the offline_access permission.")
        }

        let me = try await fetchMe(accessToken: tokens.access_token)
        let addresses = me.addresses
        guard let primary = me.primary else { throw OutlookAuthError.microsoft("no email address for this account.") }
        let key: String
        if let expected = email?.lowercased().trimmingCharacters(in: .whitespaces), !expected.isEmpty {
            guard addresses.contains(expected) else { throw OutlookAuthError.wrongAccount(expected: expected, actual: primary) }
            key = expected
        } else {
            key = primary
        }
        try store.setRefreshToken(refresh, for: key)
        revokedRefreshToken[key] = nil
        cache[key] = CachedToken(value: tokens.access_token, expiresAt: now().addingTimeInterval(TimeInterval(tokens.expires_in ?? 3600)))
        knownAddresses[key] = addresses.union([key])
        return key
    }

    // MARK: Tokens

    /// A Graph access token for the mailbox, refreshed with the stored refresh token when it has under five minutes left.
    /// `forceRefresh` unconditionally skips the cache. For 401 handling across concurrent requests, prefer `accessToken(for:failedToken:)`.
    public func accessToken(for email: String, forceRefresh: Bool = false) async throws -> String {
        try await resolveToken(for: email, forceRefresh: forceRefresh, failedToken: nil)
    }

    /// A Graph access token after a 401 on `failedToken`: bypasses the cache only when the cached token still equals
    /// `failedToken`, so concurrent 401s coalesce onto a single refresh instead of triggering redundant token rotations.
    public func accessToken(for email: String, failedToken: String) async throws -> String {
        try await resolveToken(for: email, forceRefresh: false, failedToken: failedToken)
    }

    private func resolveToken(for email: String, forceRefresh: Bool, failedToken: String?) async throws -> String {
        let key = email.lowercased()
        if !forceRefresh,
           let cached = cache[key],
           cached.value != failedToken,
           cached.expiresAt.timeIntervalSince(now()) > Self.refreshMargin {
            return cached.value
        }
        if let running = refreshing[key] { return try await running.value }
        let generation = signOutGeneration[key, default: 0]
        let task = Task { try await self.refresh(key, generation: generation) }
        refreshing[key] = task
        defer {
            if refreshing[key] == task { refreshing[key] = nil }
        }
        return try await task.value
    }

    private func refresh(_ key: String, generation: Int) async throws -> String {
        guard signOutGeneration[key, default: 0] == generation else {
            throw OutlookAuthError.notSignedIn(email: key)
        }
        guard let refreshToken = try store.refreshToken(for: key), !refreshToken.isEmpty else {
            throw OutlookAuthError.notSignedIn(email: key)
        }
        if revokedRefreshToken[key] == refreshToken {
            throw OutlookAuthError.notSignedIn(email: key)
        }
        let response = try await http.send(tokenRequest([
            ("grant_type", "refresh_token"),
            ("client_id", clientID),
            ("refresh_token", refreshToken),
            ("scope", Self.scopes),
        ]))
        // Re-check after suspension: if the user signed out while the refresh was in flight, never resurrect the token.
        guard signOutGeneration[key, default: 0] == generation else {
            throw OutlookAuthError.notSignedIn(email: key)
        }
        guard response.isSuccess else {
            let err = Self.error(from: response, email: key)
            if case .notSignedIn = err { revokedRefreshToken[key] = refreshToken }
            throw err
        }
        guard let body = try? JSONDecoder().decode(TokenBody.self, from: response.body) else {
            throw OutlookAuthError.microsoft("an unreadable token.")
        }
        // Microsoft rotates refresh tokens; keep the newest.
        if let rotated = body.refresh_token, !rotated.isEmpty, rotated != refreshToken {
            try store.setRefreshToken(rotated, for: key)
        }
        revokedRefreshToken[key] = nil
        cache[key] = CachedToken(value: body.access_token, expiresAt: now().addingTimeInterval(TimeInterval(body.expires_in ?? 3600)))
        return body.access_token
    }

    /// True when a refresh token is stored for the mailbox. It may still have been revoked.
    public func isSignedIn(_ email: String) -> Bool {
        ((try? store.refreshToken(for: email.lowercased())) ?? nil)?.isEmpty == false
    }

    /// Forgets the mailbox's tokens here and in the Keychain. It does not revoke them at Microsoft.
    public func signOut(_ email: String) throws {
        let key = email.lowercased()
        signOutGeneration[key, default: 0] += 1
        refreshing[key]?.cancel()
        refreshing[key] = nil
        cache[key] = nil
        knownAddresses[key] = nil
        revokedRefreshToken[key] = nil
        try store.removeRefreshToken(for: key)
    }

    /// Every address the mailbox sends as (the email, its primary SMTP address, its sign-in name, its aliases), lowercased.
    /// Used to tell the user's own messages apart. Falls back to just the email when /me cannot be read.
    public func addresses(for email: String) async -> Set<String> {
        let key = email.lowercased()
        if let known = knownAddresses[key] { return known }
        guard let token = try? await accessToken(for: key), let me = try? await fetchMe(accessToken: token) else { return [key] }
        let all = me.addresses.union([key])
        knownAddresses[key] = all
        return all
    }

    // MARK: Plumbing

    private func tokenRequest(_ fields: [(String, String)]) -> HTTPRequest {
        HTTPRequest(method: "POST", url: URL(string: authority + "/token")!,
                    headers: ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"],
                    body: URLBuilder.form(fields))
    }

    private func fetchMe(accessToken: String) async throws -> MeBody {
        let url = URLBuilder.url(OutlookGraphProvider.graphBase + "/me", [("$select", "mail,userPrincipalName,proxyAddresses")])
        let response = try await http.send(HTTPRequest(method: "GET", url: url, headers: [
            "Authorization": "Bearer \(accessToken)", "Accept": "application/json",
        ]))
        guard response.isSuccess else { throw GraphError.from(response) }
        guard let me = try? JSONDecoder().decode(MeBody.self, from: response.body) else {
            throw OutlookAuthError.microsoft("an unreadable profile.")
        }
        return me
    }

    /// Turns an identity-platform error body into a plain message. `email` is set when refreshing.
    static func error(from response: HTTPResponse, email: String?) -> OutlookAuthError {
        let body = try? JSONDecoder().decode(TokenErrorBody.self, from: response.body)
        let code = body?.error ?? "http_\(response.status)"
        let description = body?.error_description ?? ""
        // Microsoft's description starts with "AADSTS<n>: text" and then trace ids on later lines.
        let firstLine = description.split(whereSeparator: \.isNewline).first.map(String.init) ?? code
        let codes = Set((body?.error_codes ?? []) + aadstsCodes(in: description))

        if code == "expired_token" || codes.contains(70019) { return .codeExpired }
        if code == "authorization_declined" { return .declined }
        if !codes.isDisjoint(with: [65001, 65004, 90094, 90095, 900941]) { return .needsAdminApproval(detail: firstLine) }
        if !codes.isDisjoint(with: [53000, 53001, 53003, 530003, 50097]) { return .blockedByPolicy(detail: firstLine) }
        if codes.contains(7000218) {
            return .appSetup("Turn on \"Allow public client flows\" in the app registration's Authentication page. (\(firstLine))")
        }
        if codes.contains(700016) {
            return .appSetup("Microsoft does not know this client id. Check accounts.json and that the app is multitenant. (\(firstLine))")
        }
        if !codes.isDisjoint(with: [50020, 50194]) {
            return .appSetup("Set the app registration's account type to multitenant. (\(firstLine))")
        }
        if let email, code == "invalid_grant" || code == "interaction_required" { return .notSignedIn(email: email) }
        return .microsoft(firstLine.isEmpty ? code : firstLine)
    }

    static func aadstsCodes(in text: String) -> [Int] {
        var codes: [Int] = []
        var rest = Substring(text)
        while let range = rest.range(of: "AADSTS") {
            let digits = rest[range.upperBound...].prefix(while: \.isNumber)
            if let value = Int(digits) { codes.append(value) }
            rest = rest[range.upperBound...]
        }
        return codes
    }
}

// MARK: - Wire shapes (identity platform and /me)

struct DeviceCodeBody: Decodable {
    var device_code: String
    var user_code: String
    var verification_uri: String
    var expires_in: Int?
    var interval: Int?
    var message: String?
}

struct TokenBody: Decodable {
    var access_token: String
    var refresh_token: String?
    var expires_in: Int?
}

struct TokenErrorBody: Decodable {
    var error: String?
    var error_description: String?
    var error_codes: [Int]?
}

struct MeBody: Decodable {
    var mail: String?
    var userPrincipalName: String?
    var proxyAddresses: [String]?

    var primary: String? {
        [mail, userPrincipalName].compactMap { $0?.lowercased() }.first { $0.contains("@") }
    }

    var addresses: Set<String> {
        var all = Set([mail, userPrincipalName].compactMap { $0?.lowercased() }.filter { $0.contains("@") })
        for proxy in proxyAddresses ?? [] where proxy.lowercased().hasPrefix("smtp:") {
            all.insert(String(proxy.dropFirst(5)).lowercased())
        }
        return all
    }
}
