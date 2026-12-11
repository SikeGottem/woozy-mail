// Native Google OAuth 2.0 (PKCE + RFC 8252 loopback redirect) for one-click "Continue with Google", OS credential-store refresh-token storage, and coalesced access-token refresh for both Gmail and Google Calendar.
#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif
import WoozyMailCore

public enum GoogleAuthError: Error, LocalizedError, Hashable, Sendable {
    case missingClientConfig
    case notSignedIn(email: String)
    case declined
    case cancelled
    case timedOut(minutes: Int)
    case stateMismatch
    case loopbackFailed(String)
    case google(String)

    public var errorDescription: String? {
        switch self {
        case .missingClientConfig:
            return "This build of Woozy Mail doesn't have a Google OAuth client configured yet."
        case .notSignedIn(let email):
            return "Google sign-in expired for \(email). Open Mail Accounts and click Continue with Google to reconnect."
        case .declined:
            return "Google sign-in was cancelled in the browser. Nothing was added."
        case .cancelled:
            return "Stopped. Nothing was added."
        case .timedOut(let minutes):
            return "Nothing came back from Google in \(minutes) minutes, so sign-in stopped."
        case .stateMismatch:
            return "The browser's reply didn't match this sign-in. Try again."
        case .loopbackFailed(let reason):
            return "Couldn't open a local callback listener for Google sign-in: \(reason)"
        case .google(let text):
            return "Google sign-in failed: \(text)"
        }
    }
}

public enum GoogleSignInProgress: Hashable, Sendable {
    case openingBrowser(URL)
    case exchangingToken
}

/// Manages Google OAuth 2.0 sign-in and access-token upkeep for all connected Gmail/Google accounts.
public actor GoogleAuth {
    /// Scopes needed by Woozy Mail: read/modify/send Gmail, read/write Google Calendar, and read the user's email address.
    public static let scopes = [
        "https://www.googleapis.com/auth/gmail.modify",
        "https://www.googleapis.com/auth/calendar",
        "https://www.googleapis.com/auth/userinfo.email",
    ]
    /// Scopes for Google Gemini API via "Continue with Google" (no static API key needed).
    public static let geminiScopes = [
        "https://www.googleapis.com/auth/cloud-platform",
        "https://www.googleapis.com/auth/userinfo.email",
    ]
    public static let geminiKeychainService = "com.woozy.mail.google-gemini"
    public static let authorizationEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    public static let tokenEndpoint = "https://oauth2.googleapis.com/token"
    public static let revokeEndpoint = "https://oauth2.googleapis.com/revoke"
    public static let userInfoEndpoint = "https://www.googleapis.com/oauth2/v2/userinfo"
    public static let signInTimeout: TimeInterval = 5 * 60
    /// Refresh an access token when it has less than five minutes remaining.
    static let refreshMargin: TimeInterval = 5 * 60

    public typealias ClientResolver = @Sendable () -> GoogleOAuthClient?
    public typealias CallbackFactory = @Sendable () async throws -> any GoogleCallbackSession

    private let resolveClient: ClientResolver
    private let requestedScopes: [String]
    private let http: GoogleHTTPSending
    private let store: GoogleTokenStore
    private let callbackFactory: CallbackFactory
    private let now: @Sendable () -> Date

    private struct CachedToken { var value: String; var expiresAt: Date }
    private var cache: [String: CachedToken] = [:]
    private var refreshing: [String: Task<String, Error>] = [:]
    private var signOutGeneration: [String: Int] = [:]
    private var revokedRefreshToken: [String: String] = [:]

    /// Shared live instance for Gmail & Google Calendar keyed to `$WOOZY_MAIL_HOME`.
    public static func live(home: URL) -> GoogleAuth {
        GoogleAuth(
            resolveClient: { GoogleOAuthConfig.resolve(home: home) },
            scopes: Self.scopes,
            http: GoogleURLSessionHTTP(),
            store: PlatformGoogleTokenStore()
        )
    }

    /// Shared live instance for Google Gemini AI ("Continue with Google" in Settings → Writing).
    public static func geminiLive(home: URL) -> GoogleAuth {
        GoogleAuth(
            resolveClient: { GoogleOAuthConfig.resolve(home: home) },
            scopes: Self.geminiScopes,
            http: GoogleURLSessionHTTP(),
            store: PlatformGoogleTokenStore(service: Self.geminiKeychainService)
        )
    }

    public init(
        client: GoogleOAuthClient,
        scopes: [String] = GoogleAuth.scopes,
        http: GoogleHTTPSending = GoogleURLSessionHTTP(),
        store: GoogleTokenStore = PlatformGoogleTokenStore(),
        callbackFactory: @escaping CallbackFactory = { try await GoogleLoopbackServer.start() },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.resolveClient = { client }
        self.requestedScopes = scopes
        self.http = http
        self.store = store
        self.callbackFactory = callbackFactory
        self.now = now
    }

    public init(
        resolveClient: @escaping ClientResolver,
        scopes: [String] = GoogleAuth.scopes,
        http: GoogleHTTPSending = GoogleURLSessionHTTP(),
        store: GoogleTokenStore = PlatformGoogleTokenStore(),
        callbackFactory: @escaping CallbackFactory = { try await GoogleLoopbackServer.start() },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.resolveClient = resolveClient
        self.requestedScopes = scopes
        self.http = http
        self.store = store
        self.callbackFactory = callbackFactory
        self.now = now
    }

    public func hasClientConfig() -> Bool {
        resolveClient()?.isValid == true
    }

    // MARK: - Interactive "Continue with Google" Sign-In

    /// Runs the full one-click browser sign-in flow: starts a localhost loopback listener, emits the Google auth URL via
    /// `progress` (caller opens it in the browser), waits for the callback, exchanges the PKCE code for tokens, reads the
    /// account's email address, and stores the refresh token in the Keychain. Returns the connected email address.
    public func signIn(
        loginHint: String? = nil,
        progress: @escaping @Sendable (GoogleSignInProgress) -> Void
    ) async throws -> String {
        guard let client = resolveClient(), client.isValid else {
            throw GoogleAuthError.missingClientConfig
        }
        let verifier = Self.randomBase64URL(byteCount: 32)
        let challenge = Self.pkceChallenge(for: verifier)
        let state = Self.randomBase64URL(byteCount: 24)

        let session = try await callbackFactory()
        let authURL = Self.authorizationURL(
            clientID: client.clientID,
            redirectURI: session.redirectURI,
            state: state,
            codeChallenge: challenge,
            scopes: requestedScopes,
            loginHint: loginHint
        )
        progress(.openingBrowser(authURL))

        let callback: GoogleOAuthCallback
        do {
            callback = try await withTimeout(Self.signInTimeout, onTimeout: {
                session.cancel()
            }) {
                try await session.waitForCallback(expectedState: state)
            }
        } catch is CancellationError {
            session.cancel()
            throw GoogleAuthError.cancelled
        } catch let err as GoogleAuthError {
            session.cancel()
            throw err
        } catch {
            session.cancel()
            throw GoogleAuthError.loopbackFailed(error.localizedDescription)
        }

        if let errorCode = callback.error {
            if errorCode == "access_denied" { throw GoogleAuthError.declined }
            let detail = callback.errorDescription ?? errorCode
            throw GoogleAuthError.google(detail)
        }
        guard callback.state == state else { throw GoogleAuthError.stateMismatch }
        guard let code = callback.code, !code.isEmpty else {
            throw GoogleAuthError.google("Google returned no authorization code.")
        }

        progress(.exchangingToken)

        var fields: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("client_id", client.clientID),
            ("code", code),
            ("redirect_uri", session.redirectURI),
            ("code_verifier", verifier),
        ]
        if let secret = client.clientSecret {
            fields.append(("client_secret", secret))
        }

        let tokenResponse = try await http.send(GoogleHTTPRequest(
            method: "POST",
            url: URL(string: Self.tokenEndpoint)!,
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"],
            body: GoogleURLBuilder.form(fields)
        ))
        guard tokenResponse.isSuccess else {
            throw Self.parseTokenError(tokenResponse, email: nil)
        }
        guard let tokens = try? JSONDecoder().decode(GoogleTokenResponse.self, from: tokenResponse.body),
              !tokens.access_token.isEmpty else {
            throw GoogleAuthError.google("Google returned an unreadable token.")
        }

        let email = try await fetchUserEmail(accessToken: tokens.access_token)
        let key = email.lowercased()

        // If Google did not issue a new refresh_token (rare with prompt=consent, but possible), keep any existing one.
        if let refresh = tokens.refresh_token, !refresh.isEmpty {
            try store.setRefreshToken(refresh, for: key)
        } else if (try? store.refreshToken(for: key)) == nil {
            throw GoogleAuthError.google("Google did not issue a refresh token. Try signing in again and grant full access.")
        }

        revokedRefreshToken[key] = nil
        let expiresIn = TimeInterval(tokens.expires_in ?? 3600)
        cache[key] = CachedToken(value: tokens.access_token, expiresAt: now().addingTimeInterval(expiresIn))
        return key
    }

    // MARK: - Access Tokens & Refresh

    public func accessToken(for email: String, forceRefresh: Bool = false) async throws -> String {
        try await resolveToken(for: email, forceRefresh: forceRefresh, failedToken: nil)
    }

    /// Coalesces concurrent 401 refreshes for the same failed access token onto a single refresh request.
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
        if let running = refreshing[key] {
            return try await running.value
        }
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
            throw GoogleAuthError.notSignedIn(email: key)
        }
        guard let client = resolveClient(), client.isValid else {
            throw GoogleAuthError.missingClientConfig
        }
        guard let refreshToken = try store.refreshToken(for: key), !refreshToken.isEmpty else {
            throw GoogleAuthError.notSignedIn(email: key)
        }
        if revokedRefreshToken[key] == refreshToken {
            throw GoogleAuthError.notSignedIn(email: key)
        }

        var fields: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("client_id", client.clientID),
            ("refresh_token", refreshToken),
        ]
        if let secret = client.clientSecret {
            fields.append(("client_secret", secret))
        }

        let response = try await http.send(GoogleHTTPRequest(
            method: "POST",
            url: URL(string: Self.tokenEndpoint)!,
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"],
            body: GoogleURLBuilder.form(fields)
        ))
        guard signOutGeneration[key, default: 0] == generation else {
            throw GoogleAuthError.notSignedIn(email: key)
        }
        guard response.isSuccess else {
            let err = Self.parseTokenError(response, email: key)
            if case .notSignedIn = err { revokedRefreshToken[key] = refreshToken }
            throw err
        }
        guard let body = try? JSONDecoder().decode(GoogleTokenResponse.self, from: response.body),
              !body.access_token.isEmpty else {
            throw GoogleAuthError.google("Google returned an unreadable token.")
        }
        if let rotated = body.refresh_token, !rotated.isEmpty, rotated != refreshToken {
            try store.setRefreshToken(rotated, for: key)
        }
        revokedRefreshToken[key] = nil
        cache[key] = CachedToken(value: body.access_token, expiresAt: now().addingTimeInterval(TimeInterval(body.expires_in ?? 3600)))
        return body.access_token
    }

    public func isSignedIn(_ email: String) -> Bool {
        ((try? store.refreshToken(for: email.lowercased())) ?? nil)?.isEmpty == false
    }

    public func signedInEmails() -> [String] {
        store.signedInEmails()
    }

    /// The first signed-in Google email in this store (used by single-account services like Google Gemini AI).
    public func primarySignedInEmail() -> String? {
        store.signedInEmails().first
    }

    /// Convenience access token lookup for single-account services like Google Gemini AI.
    public func primaryAccessToken(failedToken: String? = nil) async throws -> String? {
        guard let email = store.signedInEmails().first else { return nil }
        if let failedToken {
            return try await accessToken(for: email, failedToken: failedToken)
        }
        return try await accessToken(for: email)
    }

    /// Signs out every account stored in this GoogleAuth instance (used when switching or signing out of Google Gemini).
    public func signOutAll() async throws {
        for email in store.signedInEmails() {
            try await signOut(email)
        }
    }

    /// Removes the account's tokens from memory and the Keychain, and best-effort revokes the refresh token at Google.
    public func signOut(_ email: String) async throws {
        let key = email.lowercased()
        let existing = try? store.refreshToken(for: key)
        signOutGeneration[key, default: 0] += 1
        refreshing[key]?.cancel()
        refreshing[key] = nil
        cache[key] = nil
        revokedRefreshToken[key] = nil
        try store.removeRefreshToken(for: key)
        if let existing, !existing.isEmpty {
            _ = try? await http.send(GoogleHTTPRequest(
                method: "POST",
                url: URL(string: Self.revokeEndpoint)!,
                headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: GoogleURLBuilder.form([("token", existing)])
            ))
        }
    }

    // MARK: - Helpers

    private func fetchUserEmail(accessToken: String) async throws -> String {
        let response = try await http.send(GoogleHTTPRequest(
            method: "GET",
            url: URL(string: Self.userInfoEndpoint)!,
            headers: ["Authorization": "Bearer \(accessToken)", "Accept": "application/json"]
        ))
        guard response.isSuccess else {
            throw GoogleAuthError.google("Couldn't read the Google account's email address (HTTP \(response.status)).")
        }
        struct UserInfo: Decodable { var email: String? }
        guard let info = try? JSONDecoder().decode(UserInfo.self, from: response.body),
              let email = info.email?.trimmingCharacters(in: .whitespacesAndNewlines),
              email.contains("@") else {
            throw GoogleAuthError.google("Google didn't return an email address for this account.")
        }
        return email
    }

    public static func authorizationURL(
        clientID: String,
        redirectURI: String,
        state: String,
        codeChallenge: String,
        scopes: [String] = GoogleAuth.scopes,
        loginHint: String? = nil
    ) -> URL {
        var params: [(String, String)] = [
            ("client_id", clientID),
            ("redirect_uri", redirectURI),
            ("response_type", "code"),
            ("scope", scopes.joined(separator: " ")),
            ("access_type", "offline"),
            ("prompt", "consent select_account"),
            ("state", state),
            ("code_challenge", codeChallenge),
            ("code_challenge_method", "S256"),
        ]
        if let hint = loginHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            params.append(("login_hint", hint))
        }
        return GoogleURLBuilder.url(authorizationEndpoint, params)
    }

    /// True only for Google's HTTPS OAuth authorization host (`https://accounts.google.com/...`), so callers never open untrusted schemes or hosts.
    public static func isAllowedAuthorizationURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "accounts.google.com"
    }

    public static func pkceChallenge(for verifier: String) -> String {
        let input = Data(verifier.utf8)
        #if canImport(CryptoKit)
        let digest = Data(SHA256.hash(data: input))
        #else
        let digest = GooglePortableSHA256.hash(input)
        #endif
        return base64URL(digest)
    }

    public static func randomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: max(16, byteCount))
        #if canImport(Security)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for i in bytes.indices { bytes[i] = rng.next() }
        }
        #else
        // Swift's SystemRandomNumberGenerator uses BCryptGenRandom on Windows and getrandom on Linux.
        var rng = SystemRandomNumberGenerator()
        for i in bytes.indices { bytes[i] = rng.next() }
        #endif
        return base64URL(Data(bytes))
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func parseTokenError(_ response: GoogleHTTPResponse, email: String?) -> GoogleAuthError {
        struct ErrorBody: Decodable { var error: String?; var error_description: String? }
        let body = try? JSONDecoder().decode(ErrorBody.self, from: response.body)
        let code = body?.error?.lowercased() ?? ""
        let desc = body?.error_description ?? ""
        if let email, code == "invalid_grant" || response.status == 401 {
            return .notSignedIn(email: email)
        }
        if code == "access_denied" { return .declined }
        let message = desc.isEmpty ? (code.isEmpty ? "HTTP \(response.status)" : code) : desc
        return .google(message)
    }

    private func withTimeout<T: Sendable>(
        _ seconds: TimeInterval,
        onTimeout: @escaping @Sendable () -> Void,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let minutes = max(1, Int((seconds / 60).rounded()))
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0.1, seconds) * 1_000_000_000))
                onTimeout()
                throw GoogleAuthError.timedOut(minutes: minutes)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }
}

private struct GoogleTokenResponse: Decodable {
    var access_token: String
    var refresh_token: String?
    var expires_in: Int?
}
