// Discovers Gmail accounts from native Google OAuth (accounts.json + Keychain) and, as a seamless migration fallback, legacy gog accounts.
import Foundation
import WoozyMailCore

public enum GmailAccounts {
    /// Accounts from native Google OAuth (`accounts.json` with `"auth": "oauth"` or Keychain tokens) merged with any legacy `gog auth list` accounts.
    public static func discover(
        home: URL? = nil,
        tokenStore: GoogleTokenStore = KeychainGoogleTokenStore(),
        runner: CommandRunning = ProcessRunner()
    ) async -> [MailAccount] {
        await list(home: home, tokenStore: tokenStore, runner: runner) ?? []
    }

    /// Reads native OAuth Gmail accounts recorded in `accounts.json`.
    public static func nativeAccounts(home: URL) -> [MailAccount] {
        let url = home.appendingPathComponent("accounts.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = (root["gmail"] as? [String: Any])?["accounts"] as? [[String: Any]] else {
            return []
        }
        var accounts: [MailAccount] = []
        var seen = Set<String>()
        for entry in entries {
            guard (entry["auth"] as? String)?.lowercased() == "oauth",
                  let email = (entry["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  email.contains("@"),
                  seen.insert(email.lowercased()).inserted else { continue }
            let index = accounts.count
            let label = (entry["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalLabel = (label?.isEmpty == false) ? label! : (index == 0 ? "Personal" : "Gmail \(index + 1)")
            let colorIndex = (entry["colorIndex"] as? NSNumber)?.intValue ?? index
            accounts.append(MailAccount(email: email, kind: .gmail, label: finalLabel, colorIndex: colorIndex))
        }
        return accounts
    }

    /// True when the account has a native Google OAuth refresh token in Keychain or is recorded as `"auth": "oauth"` in `accounts.json`.
    public static func isNative(_ email: String, home: URL, tokenStore: GoogleTokenStore = KeychainGoogleTokenStore()) -> Bool {
        let key = email.lowercased()
        if ((try? tokenStore.refreshToken(for: key)) ?? nil)?.isEmpty == false {
            return true
        }
        return nativeAccounts(home: home).contains { $0.id == key }
    }

    /// Records a Gmail account signed in via native "Continue with Google" in `accounts.json`, clearing any previous `hidden` flag.
    public static func addNative(_ email: String, home: URL) throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("@") else { throw MailError("That doesn't look like an email address.") }
        let url = home.appendingPathComponent("accounts.json")
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: url), !data.isEmpty {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw MailError("accounts.json is not a JSON object.")
            }
            root = object
        }
        var gmail = root["gmail"] as? [String: Any] ?? [:]
        var entries = gmail["accounts"] as? [[String: Any]] ?? []
        let key = trimmed.lowercased()
        if let index = entries.firstIndex(where: { ($0["email"] as? String)?.lowercased() == key }) {
            entries[index]["email"] = trimmed
            entries[index]["auth"] = "oauth"
            entries[index]["hidden"] = nil
        } else {
            entries.append(["email": trimmed, "auth": "oauth"])
        }
        gmail["accounts"] = entries
        root["gmail"] = gmail
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }

    /// Removes a native Google OAuth account entry from `accounts.json`.
    public static func removeNative(_ email: String, home: URL) throws {
        let url = home.appendingPathComponent("accounts.json")
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var gmail = root["gmail"] as? [String: Any],
              var entries = gmail["accounts"] as? [[String: Any]] else { return }
        let key = email.lowercased()
        entries.removeAll { ($0["email"] as? String)?.lowercased() == key }
        gmail["accounts"] = entries
        root["gmail"] = gmail
        let encoded = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try encoded.write(to: url, options: .atomic)
    }

    /// Returns native OAuth accounts merged with any legacy `gog` accounts.
    /// Returns nil only when `home` has no native accounts AND `gog` could not be asked (preserving existing reload behavior).
    public static func list(
        home: URL? = nil,
        tokenStore: GoogleTokenStore = KeychainGoogleTokenStore(),
        runner: CommandRunning = ProcessRunner()
    ) async -> [MailAccount]? {
        var combined: [MailAccount] = []
        var seen = Set<String>()

        if let home {
            for account in nativeAccounts(home: home) {
                if seen.insert(account.id).inserted {
                    combined.append(account)
                }
            }
        }

        // Legacy gog accounts (only queried if gog is installed on this Mac).
        let gogResult = await listGog(runner: runner)
        if let gogAccounts = gogResult {
            for account in gogAccounts {
                guard seen.insert(account.id).inserted else { continue }
                let index = combined.count
                combined.append(MailAccount(
                    email: account.email,
                    kind: .gmail,
                    label: index == 0 ? "Personal" : "Gmail \(index + 1)",
                    colorIndex: index
                ))
            }
            return combined
        }

        // gog isn't installed or failed: if we have native accounts (or home was provided and gog isn't installed), return native list.
        if !combined.isEmpty { return combined }
        if home != nil, Tool.find("gog") == nil { return [] }
        return nil
    }

    private static func listGog(runner: CommandRunning) async -> [MailAccount]? {
        let found = Tool.find("gog")
        if found == nil, runner is ProcessRunner { return nil }
        let gog = found ?? "/opt/homebrew/bin/gog"
        guard let result = try? await runner.run(gog, ["auth", "list", "--no-input"], stdin: nil, environment: nil, timeout: 30),
              result.succeeded else { return nil }
        return parse(result.stdout)
    }

    static func parse(_ output: String) -> [MailAccount] {
        var accounts: [MailAccount] = []
        var seen = Set<String>()
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 3, fields[0].contains("@") else { continue }
            let services = fields[2].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard services.contains("gmail"), seen.insert(fields[0].lowercased()).inserted else { continue }
            let index = accounts.count
            accounts.append(MailAccount(email: fields[0], kind: .gmail, label: index == 0 ? "Personal" : "Gmail \(index + 1)", colorIndex: index))
        }
        return accounts
    }
}
