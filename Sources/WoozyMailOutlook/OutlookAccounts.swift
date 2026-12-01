// Reads and writes the "outlook" part of accounts.json in the Woozy Mail home: the app's client id, tenant and Outlook mailboxes.
import Foundation
import WoozyMailCore

/// The "outlook" object in accounts.json:
/// `{"outlook": {"clientID": "...", "tenant": "organizations", "accounts": [{"email": "...", "label": "Work"}]}}`
public struct OutlookSettings: Hashable, Sendable {
    public struct Account: Hashable, Sendable {
        public var email: String
        public var label: String
        public var colorIndex: Int?
        public init(email: String, label: String = "Work", colorIndex: Int? = nil) {
            self.email = email; self.label = label; self.colorIndex = colorIndex
        }
    }

    public var clientID: String
    public var tenant: String
    public var accounts: [Account]

    public init(clientID: String, tenant: String = "organizations", accounts: [Account] = []) {
        self.clientID = clientID; self.tenant = tenant; self.accounts = accounts
    }

    /// False until an app registration's client id is filled in.
    public var hasClientID: Bool { !clientID.trimmingCharacters(in: .whitespaces).isEmpty }
}

public enum OutlookAccounts {
    /// `$WOOZY_MAIL_HOME`, else `~/.woozy-mail`.
    public static func home(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let custom = environment["WOOZY_MAIL_HOME"], !custom.isEmpty { return URL(fileURLWithPath: custom, isDirectory: true) }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(".woozy-mail", isDirectory: true)
    }

    public static func file(home: URL) -> URL { home.appendingPathComponent("accounts.json") }

    /// The Outlook mailboxes listed in accounts.json, or none when the file or key is missing or unreadable.
    public static func configured() -> [MailAccount] { configured(home: home()) }

    public static func configured(home: URL) -> [MailAccount] {
        guard let settings = try? load(home: home) else { return [] }
        return settings.accounts.compactMap { entry in
            let email = entry.email.trimmingCharacters(in: .whitespaces)
            guard email.contains("@") else { return nil }
            return MailAccount(email: email, kind: .outlook, label: entry.label.isEmpty ? "Outlook" : entry.label, colorIndex: entry.colorIndex ?? 0)
        }
    }

    /// A sign-in helper for the configured app registration, or nil when no client id is set yet.
    public static func makeAuth(home: URL = home()) -> OutlookAuth? {
        guard let settings = try? load(home: home), settings.hasClientID else { return nil }
        return OutlookAuth(clientID: settings.clientID, tenant: settings.tenant)
    }

    /// The "outlook" key, or nil when the file or the key is not there.
    public static func load(home: URL = home()) throws -> OutlookSettings? {
        let root = try readRoot(file(home: home))
        guard let outlook = root["outlook"] as? [String: Any] else { return nil }
        let accounts = (outlook["accounts"] as? [[String: Any]] ?? []).compactMap { entry -> OutlookSettings.Account? in
            guard let email = entry["email"] as? String else { return nil }
            return OutlookSettings.Account(email: email, label: entry["label"] as? String ?? "Outlook",
                                           colorIndex: (entry["colorIndex"] as? NSNumber)?.intValue)
        }
        return OutlookSettings(clientID: outlook["clientID"] as? String ?? "",
                               tenant: (outlook["tenant"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "organizations",
                               accounts: accounts)
    }

    /// Writes only the "outlook" key. Other top-level keys, unknown keys inside "outlook", and unknown keys on an account
    /// entry (matched by email) are kept as they were.
    public static func save(_ settings: OutlookSettings, home: URL = home()) throws {
        let url = file(home: home)
        var root = try readRoot(url)
        var outlook = root["outlook"] as? [String: Any] ?? [:]
        let oldEntries = outlook["accounts"] as? [[String: Any]] ?? []
        outlook["clientID"] = settings.clientID
        outlook["tenant"] = settings.tenant
        outlook["accounts"] = settings.accounts.map { account -> [String: Any] in
            var entry = oldEntries.first { ($0["email"] as? String)?.lowercased() == account.email.lowercased() } ?? [:]
            entry["email"] = account.email
            entry["label"] = account.label
            if let colorIndex = account.colorIndex { entry["colorIndex"] = colorIndex } else { entry["colorIndex"] = nil }
            return entry
        }
        root["outlook"] = outlook
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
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
