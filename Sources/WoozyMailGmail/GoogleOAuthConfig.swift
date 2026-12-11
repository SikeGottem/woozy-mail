// Resolves the Google Desktop OAuth client configuration without ever hardcoding secrets in source: checks bundled Info.plist, environment variables, ~/.woozy-mail/google-oauth.json, and (for local dev migration) existing gogcli credentials.
import Foundation
import WoozyMailCore

public struct GoogleOAuthClient: Hashable, Sendable {
    public var clientID: String
    /// Google Desktop OAuth clients include a client_secret (treated by Google as non-confidential for installed apps, still never committed to git).
    public var clientSecret: String?

    public init(clientID: String, clientSecret: String? = nil) {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientSecret = (secret?.isEmpty == false) ? secret : nil
    }

    public var isValid: Bool {
        !clientID.isEmpty && clientID.contains(".apps.googleusercontent.com")
    }
}

public enum GoogleOAuthConfig {
    /// Bundled Info.plist keys injected at release/package time.
    public static let infoPlistClientIDKey = "GoogleOAuthClientID"
    public static let infoPlistClientSecretKey = "GoogleOAuthClientSecret"

    /// Local override file under `$WOOZY_MAIL_HOME` (default `~/.woozy-mail/google-oauth.json`).
    public static func file(home: URL) -> URL {
        home.appendingPathComponent("google-oauth.json")
    }

    /// Resolves the active Google OAuth client in priority order:
    /// 1. Process environment (`WOOZY_GOOGLE_CLIENT_ID` / `WOOZY_GOOGLE_CLIENT_SECRET`)
    /// 2. User-imported `~/.woozy-mail/google-oauth.json`
    /// 3. App bundle `Info.plist` (`GoogleOAuthClientID` / `GoogleOAuthClientSecret`, embedded in shipped releases)
    /// 4. Existing `~/Library/Application Support/gogcli/credentials.json` (seamless dev/migration fallback)
    public static func resolve(
        home: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        checkGogFallback: Bool = true
    ) -> GoogleOAuthClient? {
        if let envID = PlatformPaths.environmentValue("WOOZY_GOOGLE_CLIENT_ID", in: environment)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envID.isEmpty {
            let envSecret = PlatformPaths.environmentValue("WOOZY_GOOGLE_CLIENT_SECRET", in: environment)
            let client = GoogleOAuthClient(clientID: envID, clientSecret: envSecret)
            if client.isValid { return client }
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

    /// Parses either Google Cloud's downloaded `client_secret_*.json` (`{"installed": {"client_id": ..., "client_secret": ...}}`)
    /// or a flat `{"client_id": ..., "client_secret": ...}` JSON object.
    public static func parse(_ data: Data) -> GoogleOAuthClient? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let body: [String: Any]
        if let installed = root["installed"] as? [String: Any] {
            body = installed
        } else if let web = root["web"] as? [String: Any] {
            body = web
        } else {
            body = root
        }
        guard let id = body["client_id"] as? String else { return nil }
        let secret = body["client_secret"] as? String
        let client = GoogleOAuthClient(clientID: id, clientSecret: secret)
        return client.isValid ? client : nil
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
        guard client.isValid else {
            throw MailError("That file doesn't look like a Google Desktop OAuth client JSON (missing a .apps.googleusercontent.com client_id).")
        }
        var payload: [String: String] = ["client_id": client.clientID]
        if let secret = client.clientSecret { payload["client_secret"] = secret }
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
        guard let client = parse(data) else {
            throw MailError("That file isn't a valid Google OAuth Desktop client JSON.")
        }
        try save(client, home: home)
        return client
    }
}
