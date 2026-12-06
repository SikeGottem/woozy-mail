// Reads and writes the "imap" part of accounts.json (server settings only, never a password) and turns it into mail accounts.
import Foundation
import WoozyMailCore

/// How a connection is secured. There is deliberately no plain-text case: a server that will not do TLS is refused.
public enum ServerSecurity: String, Codable, Hashable, Sendable, CaseIterable {
    /// TLS from the first byte (IMAP 993, SMTP 465).
    case tls
    /// A plain connection upgraded with STARTTLS before anything else is said (IMAP 143, SMTP 587). The upgrade is required.
    case startTLS = "starttls"

    public var words: String {
        switch self {
        case .tls: "SSL/TLS"
        case .startTLS: "STARTTLS"
        }
    }
}

/// One server: where it is and how it is secured.
public struct ServerSettings: Codable, Hashable, Sendable {
    public var host: String
    public var port: Int
    public var security: ServerSecurity
    /// The name to sign in with. Often the full address; iCloud's IMAP wants only the part before the @.
    public var username: String

    public init(host: String, port: Int, security: ServerSecurity, username: String) {
        self.host = host; self.port = port; self.security = security; self.username = username
    }

    /// A host name with no spaces, slashes or control characters, and a port in range.
    public var isUsable: Bool {
        let h = host.trimmingCharacters(in: .whitespaces)
        return !h.isEmpty && h.range(of: #"^[A-Za-z0-9.\-]+$"#, options: .regularExpression) != nil && (1...65535).contains(port)
            && !username.trimmingCharacters(in: .whitespaces).isEmpty && !username.contains(where: { $0.isNewline || $0 == "\0" })
    }
}

/// One IMAP mailbox as accounts.json keeps it. There is no password here on purpose: it lives only in the Keychain.
public struct IMAPAccountSettings: Codable, Hashable, Sendable {
    public var email: String
    public var label: String
    public var colorIndex: Int?
    public var imap: ServerSettings
    public var smtp: ServerSettings

    public init(email: String, label: String, colorIndex: Int? = nil, imap: ServerSettings, smtp: ServerSettings) {
        self.email = email; self.label = label; self.colorIndex = colorIndex; self.imap = imap; self.smtp = smtp
    }

    public var account: MailAccount {
        MailAccount(email: email, kind: .imap, label: label.trimmingCharacters(in: .whitespaces).isEmpty ? "Mail" : label, colorIndex: colorIndex ?? 0)
    }
}

/// The "imap" object in accounts.json: `{"imap": {"accounts": [{"email": "...", "label": "...", "imap": {...}, "smtp": {...}}]}}`.
public enum IMAPAccounts {
    public static func file(home: URL) -> URL { home.appendingPathComponent("accounts.json") }

    /// Every IMAP mailbox in accounts.json that can be read. An entry that does not decode (a security value that is neither
    /// "tls" nor "starttls", a missing server) is left out rather than guessed at.
    public static func load(home: URL) -> [IMAPAccountSettings] {
        guard let root = try? readRoot(file(home: home)), let imap = root["imap"] as? [String: Any],
              let entries = imap["accounts"] as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            var clean = entry
            // Even if a hand-edited file holds one, a password is never read from here.
            clean["password"] = nil
            guard let data = try? JSONSerialization.data(withJSONObject: clean),
                  let settings = try? JSONDecoder().decode(IMAPAccountSettings.self, from: data),
                  settings.email.contains("@"), settings.imap.isUsable, settings.smtp.isUsable else { return nil }
            return settings
        }
    }

    /// Adds or replaces the entry for `settings.email`, keeping every other key in the file as it was.
    public static func upsert(_ settings: IMAPAccountSettings, home: URL) throws {
        var all = load(home: home).filter { $0.email.lowercased() != settings.email.lowercased() }
        all.append(settings)
        try save(all, home: home)
    }

    /// Takes the entry for `email` out of the file. Other keys stay.
    public static func remove(email: String, home: URL) throws {
        try save(load(home: home).filter { $0.email.lowercased() != email.lowercased() }, home: home)
    }

    /// Writes only the "imap" key, as a private file in one step.
    public static func save(_ accounts: [IMAPAccountSettings], home: URL) throws {
        let url = file(home: home)
        var root = try readRoot(url)
        let encoder = JSONEncoder()
        let list = try accounts.map { try JSONSerialization.jsonObject(with: encoder.encode($0)) }
        var imap = root["imap"] as? [String: Any] ?? [:]
        imap["accounts"] = list
        root["imap"] = imap
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func readRoot(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        if data.isEmpty { return [:] }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MailError("accounts.json is not a JSON object.")
        }
        return root
    }
}

/// Server settings for well-known mail services, from their own help pages, and a plain guess for any other domain.
/// Nothing here goes on the network: no autoconfig lookup is made with the user's domain.
public enum ProviderTable {
    public struct Entry: Hashable, Sendable {
        public var name: String
        public var imap: ServerSettings
        public var smtp: ServerSettings
        /// Where that service hands out app passwords, in words.
        public var appPasswordHint: String
        /// False for a guess, which the user should check.
        public var isKnown: Bool
    }

    /// The settings for an address, or nil when it is not an address.
    public static func lookup(email: String) -> Entry? {
        let address = email.trimmingCharacters(in: .whitespaces)
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasSuffix(".") else { return nil }
        let local = String(parts[0]), domain = parts[1].lowercased()
        if ["icloud.com", "me.com", "mac.com"].contains(domain) {
            // Apple: IMAP usually takes just the name before the @; SMTP takes the full address.
            return Entry(name: "iCloud",
                         imap: ServerSettings(host: "imap.mail.me.com", port: 993, security: .tls, username: local),
                         smtp: ServerSettings(host: "smtp.mail.me.com", port: 587, security: .startTLS, username: address),
                         appPasswordHint: "Make an app-specific password at account.apple.com, under Sign-In and Security.", isKnown: true)
        }
        if ["fastmail.com", "fastmail.fm"].contains(domain) {
            return Entry(name: "Fastmail",
                         imap: ServerSettings(host: "imap.fastmail.com", port: 993, security: .tls, username: address),
                         smtp: ServerSettings(host: "smtp.fastmail.com", port: 465, security: .tls, username: address),
                         appPasswordHint: "Make an app password in Fastmail's Settings, under Privacy & Security.", isKnown: true)
        }
        if domain.hasPrefix("yahoo.") || ["ymail.com", "rocketmail.com"].contains(domain) {
            return Entry(name: "Yahoo",
                         imap: ServerSettings(host: "imap.mail.yahoo.com", port: 993, security: .tls, username: address),
                         smtp: ServerSettings(host: "smtp.mail.yahoo.com", port: 465, security: .tls, username: address),
                         appPasswordHint: "Make an app password in Yahoo's Account Security settings.", isKnown: true)
        }
        return Entry(name: domain,
                     imap: ServerSettings(host: "imap.\(domain)", port: 993, security: .tls, username: address),
                     smtp: ServerSettings(host: "smtp.\(domain)", port: 465, security: .tls, username: address),
                     appPasswordHint: "Your mail service's help pages say whether it needs an app password.", isKnown: false)
    }

    /// Gmail and Outlook are connected their own way; their IMAP needs OAuth, which this does not do.
    public static func isOAuthOnly(email: String) -> Bool {
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        return ["gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "msn.com"].contains(domain)
    }
}
