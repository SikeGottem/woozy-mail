// Resolves the Google Desktop OAuth client configuration without ever hardcoding secrets in source: checks env vars, WOOZY_GOOGLE_OAUTH_FILE, ~/.woozy-mail/google-oauth.json, bundled Info.plist or google-oauth.json beside the executable, and legacy gogcli credentials.
import Foundation
import WoozyMailCore

public struct GoogleOAuthClient: Hashable, Sendable {
    public var clientID: String
    /// Google Desktop OAuth clients include a client_secret (required by Google's /token endpoint even with PKCE; treated by Google as a non-confidential app identifier for installed apps, still never committed to git).
    public var clientSecret: String?

    public init(clientID: String, clientSecret: String? = nil) {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientSecret = (secret?.isEmpty == false) ? secret : nil
    }

    public static let clientIDSuffix = ".apps.googleusercontent.com"

    public var hasValidClientID: Bool {
        Self.isValidClientID(clientID)
    }

    public var hasValidClientSecret: Bool {
        Self.isValidClientSecret(clientSecret)
    }

    public var isValid: Bool {
        hasValidClientID && hasValidClientSecret
    }

    static func isValidClientID(_ raw: String) -> Bool {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.hasSuffix(clientIDSuffix), id.count > clientIDSuffix.count else { return false }
        let prefix = String(id.dropLast(clientIDSuffix.count))
        guard !prefix.isEmpty, !prefix.hasPrefix("."), !prefix.hasSuffix("."), !prefix.contains("..") else {
            return false
        }
        let allowed = prefix.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x30 && scalar.value <= 0x39) || // 0-9
            (scalar.value >= 0x41 && scalar.value <= 0x5A) || // A-Z
            (scalar.value >= 0x61 && scalar.value <= 0x7A) || // a-z
            scalar == "." || scalar == "-" || scalar == "_"
        }
        guard allowed else { return false }
        let lower = prefix.lowercased()
        let placeholderPrefixes = ["your_", "your-", "replace", "example", "placeholder", "client_id", "client-id"]
        if placeholderPrefixes.contains(where: { lower.hasPrefix($0) }) { return false }
        return true
    }

    static func isValidClientSecret(_ raw: String?) -> Bool {
        guard let secret = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty else {
            return false
        }
        if secret.contains(where: { $0.isWhitespace || $0.isNewline }) { return false }
        let lower = secret.lowercased()
        if lower == "..." || lower == "your_client_secret" || lower == "client_secret" || lower == "placeholder" || lower.hasPrefix("your_") || lower.hasPrefix("replace") {
            return false
        }
        return true
    }
}

public enum GoogleOAuthConfig {
    /// Bundled Info.plist keys injected at release/package time.
    public static let infoPlistClientIDKey = "GoogleOAuthClientID"
    public static let infoPlistClientSecretKey = "GoogleOAuthClientSecret"
    /// Optional environment variable pointing to an explicit override Desktop OAuth client JSON file (takes priority over `<home>/google-oauth.json`).
    public static let oauthFileEnvKey = "WOOZY_GOOGLE_OAUTH_FILE"
    /// Optional environment variable set by the Windows Electron host pointing to the packaged `google-oauth.json` (lower priority than user `<home>/google-oauth.json`).
    public static let bundledOAuthFileEnvKey = "WOOZY_GOOGLE_BUNDLED_OAUTH_FILE"

    /// Local override file under `$WOOZY_MAIL_HOME` (default `~/.woozy-mail/google-oauth.json`).
    public static func file(home: URL) -> URL {
        home.appendingPathComponent("google-oauth.json")
    }

    /// True when the user has a local `<home>/google-oauth.json` override file on disk.
    public static func hasUserOverride(home: URL) -> Bool {
        FileManager.default.fileExists(atPath: file(home: home).path)
    }

    /// Removes the local `<home>/google-oauth.json` override file if present so bundled config takes over again.
    public static func removeOverride(home: URL) throws {
        let target = file(home: home)
        guard FileManager.default.fileExists(atPath: target.path) else { return }
        try FileManager.default.removeItem(at: target)
    }

    /// Default directories searched for a release-bundled `google-oauth.json` (beside the executable and its parent resources directory).
    public static func defaultBundledSearchDirectories() -> [URL] {
        guard let exeURL = Bundle.main.executableURL?.standardizedFileURL else { return [] }
        let exeDir = exeURL.deletingLastPathComponent()
        let parentDir = exeDir.deletingLastPathComponent()
        var dirs: [URL] = [exeDir]
        if parentDir.path != exeDir.path {
            dirs.append(parentDir)
        }
        return dirs
    }

    /// Resolves the active Google OAuth client in priority order:
    /// 1. Process environment (`WOOZY_GOOGLE_CLIENT_ID` / `WOOZY_GOOGLE_CLIENT_SECRET`)
    /// 2. Explicit file path in `WOOZY_GOOGLE_OAUTH_FILE`
    /// 3. User-imported `<home>/google-oauth.json`
    /// 4. App bundle `Info.plist` (`GoogleOAuthClientID` / `GoogleOAuthClientSecret`, embedded in macOS releases)
    /// 5. Bundled `google-oauth.json` beside the executable or its parent `resources/` folder (Windows & standalone builds)
    /// 6. Existing `gogcli/credentials.json` (seamless dev/migration fallback)
    public static func resolve(
        home: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        bundledSearchDirectories: [URL]? = nil,
        checkGogFallback: Bool = true
    ) -> GoogleOAuthClient? {
        if let envID = PlatformPaths.environmentValue("WOOZY_GOOGLE_CLIENT_ID", in: environment, caseInsensitive: true)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envID.isEmpty {
            let envSecret = PlatformPaths.environmentValue("WOOZY_GOOGLE_CLIENT_SECRET", in: environment, caseInsensitive: true)
            let client = GoogleOAuthClient(clientID: envID, clientSecret: envSecret)
            if client.isValid { return client }
        }

        if let envFile = PlatformPaths.environmentValue(oauthFileEnvKey, in: environment, caseInsensitive: true)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envFile.isEmpty {
            let url = URL(fileURLWithPath: envFile)
            if let data = try? Data(contentsOf: url),
               let parsed = parse(data), parsed.isValid {
                return parsed
            }
        }

        if let data = try? Data(contentsOf: file(home: home)),
           let parsed = parse(data), parsed.isValid {
            return parsed
        }

        if let plistID = (infoDictionary?[infoPlistClientIDKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !plistID.isEmpty {
            let plistSecret = infoDictionary?[infoPlistClientSecretKey] as? String
            let client = GoogleOAuthClient(clientID: plistID, clientSecret: plistSecret)
            if client.isValid { return client }
        }

        if let bundledFile = PlatformPaths.environmentValue(bundledOAuthFileEnvKey, in: environment, caseInsensitive: true)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !bundledFile.isEmpty {
            let url = URL(fileURLWithPath: bundledFile)
            if let data = try? Data(contentsOf: url),
               let parsed = parse(data), parsed.isValid {
                return parsed
            }
        }

        let searchDirs = bundledSearchDirectories ?? defaultBundledSearchDirectories()
        for dir in searchDirs {
            let candidate = dir.appendingPathComponent("google-oauth.json")
            if let data = try? Data(contentsOf: candidate),
               let parsed = parse(data), parsed.isValid {
                return parsed
            }
        }

        if checkGogFallback {
            for gogCreds in gogCredentialsCandidates(environment: environment) {
                if let data = try? Data(contentsOf: gogCreds),
                   let parsed = parse(data), parsed.isValid {
                    return parsed
                }
            }
        }

        return nil
    }

    /// Parses either Google Cloud's downloaded Desktop `client_secret_*.json` (`{"installed": {"client_id": ..., "client_secret": ...}}`)
    /// or a flat `{"client_id": ..., "client_secret": ...}` JSON object. Rejects `"web"` clients and secret-less configs.
    public static func parse(_ data: Data) -> GoogleOAuthClient? {
        try? parseStrict(data)
    }

    /// Strict parser that returns actionable validation errors (distinguishing `"web"` clients, missing `client_secret`, and invalid `client_id`).
    public static func parseStrict(_ data: Data) throws -> GoogleOAuthClient {
        let stripped: Data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            stripped = Data(data.dropFirst(3))
        } else {
            stripped = data
        }
        guard let root = try? JSONSerialization.jsonObject(with: stripped) as? [String: Any] else {
            throw MailError("That file isn't valid JSON. Download a Desktop app OAuth 2.0 Client JSON from Google Cloud Console.")
        }
        let body: [String: Any]
        if let installed = root["installed"] as? [String: Any] {
            body = installed
        } else if root["web"] is [String: Any] {
            throw MailError("This is a Web application OAuth client JSON. Create a Desktop app OAuth 2.0 Client ID in Google Cloud Console instead (Web clients fail with redirect_uri_mismatch on local sign-in).")
        } else {
            body = root
        }
        guard let id = body["client_id"] as? String else {
            throw MailError("That JSON is missing a Google Desktop client_id (.apps.googleusercontent.com).")
        }
        let secret = body["client_secret"] as? String
        let client = GoogleOAuthClient(clientID: id, clientSecret: secret)
        guard client.hasValidClientID else {
            throw MailError("That JSON has an invalid Google OAuth client_id (expected a Desktop client ID ending in .apps.googleusercontent.com).")
        }
        guard client.hasValidClientSecret else {
            throw MailError("That JSON is missing client_secret. Google requires both client_id and client_secret from a Desktop app OAuth client JSON.")
        }
        return client
    }

    /// Candidate paths where legacy `gogcli` stores OAuth client credentials on the current platform.
    static func gogCredentialsCandidates(environment: [String: String]) -> [URL] {
        #if os(Windows)
        return windowsGogCredentialsPaths(environment: environment).map { URL(fileURLWithPath: $0) }
        #else
        return [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/gogcli/credentials.json"),
        ]
        #endif
    }

    /// Windows `gogcli` credential locations (`%APPDATA%\gogcli\credentials.json`, `%LOCALAPPDATA%\gogcli\credentials.json`,
    /// `%USERPROFILE%\AppData\Roaming\gogcli\credentials.json`), kept platform-independent for unit testing.
    static func windowsGogCredentialsPaths(environment: [String: String]) -> [String] {
        var paths: [String] = []
        var seen = Set<String>()
        func add(_ base: String?, _ parts: String...) {
            guard var dir = base?.trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty else { return }
            dir = dir.replacingOccurrences(of: "/", with: "\\")
            while dir.hasSuffix("\\") && dir.count > 3 { dir.removeLast() }
            let full = ([dir] + parts).joined(separator: "\\")
            if seen.insert(full.lowercased()).inserted { paths.append(full) }
        }
        add(PlatformPaths.environmentValue("APPDATA", in: environment, caseInsensitive: true), "gogcli", "credentials.json")
        add(PlatformPaths.environmentValue("LOCALAPPDATA", in: environment, caseInsensitive: true), "gogcli", "credentials.json")
        add(PlatformPaths.environmentValue("USERPROFILE", in: environment, caseInsensitive: true), "AppData", "Roaming", "gogcli", "credentials.json")
        return paths
    }

    /// Saves a Google OAuth client (e.g. imported from a Google Cloud `client_secret_*.json` file) into `$WOOZY_MAIL_HOME/google-oauth.json` privately and atomically.
    public static func save(_ client: GoogleOAuthClient, home: URL) throws {
        guard client.hasValidClientID else {
            throw MailError("That file doesn't look like a Google Desktop OAuth client JSON (missing a valid .apps.googleusercontent.com client_id).")
        }
        guard client.hasValidClientSecret, let secret = client.clientSecret else {
            throw MailError("That file is missing client_secret. Download a Desktop app OAuth 2.0 Client JSON from Google Cloud Console.")
        }
        let payload: [String: String] = ["client_id": client.clientID, "client_secret": secret]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        let destination = file(home: home)
        try GmailAtomicFile.write(data, to: destination, privatePermissions: true)
    }

    /// Reads and validates a Google Cloud `client_secret_*.json` file chosen by the user and saves it into `home`.
    @discardableResult
    public static func importFile(at url: URL, home: URL) throws -> GoogleOAuthClient {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw MailError("Couldn't read that file: \(error.localizedDescription)")
        }
        let client = try parseStrict(data)
        try save(client, home: home)
        return client
    }
}
