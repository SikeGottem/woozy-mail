// Discovers Gmail accounts from native Google OAuth (accounts.json + Keychain) and, as a seamless migration fallback, legacy gog accounts.
import Foundation
import WoozyMailCore

public enum GmailAccounts {
    /// Accounts from native Google OAuth (`accounts.json` with `"auth": "oauth"` or Keychain tokens) merged with any legacy `gog auth list` accounts.
    public static func discover(
        home: URL? = nil,
        tokenStore: GoogleTokenStore = PlatformGoogleTokenStore(),
        runner: CommandRunning = ProcessRunner()
    ) async -> [MailAccount] {
        await list(home: home, tokenStore: tokenStore, runner: runner) ?? []
    }

    /// Fallback executable name when `gog` is not found on disk (preserves injected test runners).
    static var defaultGogPath: String {
        #if os(Windows)
        "gog.exe"
        #else
        "/opt/homebrew/bin/gog"
        #endif
    }

    /// Resolves `gog` safely for the host OS (usable from public default arguments).
    @usableFromInline
    static func resolveGogPath() -> String? {
        resolveGogPath(
            environment: ProcessInfo.processInfo.environment,
            executableDirectory: Bundle.main.executableURL?.deletingLastPathComponent().nativeFilePath
        )
    }

    /// Resolves `gog` safely for the host OS. On Windows, strictly accepts `.exe` PE binaries and skips
    /// `.bat`/`.cmd`/`.ps1` wrappers (preventing implicit `cmd.exe` shell execution) and Microsoft Store stubs.
    static func resolveGogPath(
        environment: [String: String],
        executableDirectory: String?
    ) -> String? {
        #if os(Windows)
        let fm = FileManager.default
        let isRealFile: (String) -> Bool = { path in
            guard isSafeWindowsExecutable(path) else { return false }
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
        }
        if let override = PlatformPaths.environmentValue("WOOZY_GOG_PATH", in: environment, caseInsensitive: true)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty,
           isRealFile(override) {
            return override
        }
        if let found = Tool.find("gog"), isRealFile(found) {
            return found
        }
        return windowsGogCandidates(environment: environment, executableDirectory: executableDirectory).first(where: isRealFile)
        #else
        return Tool.find("gog")
        #endif
    }

    /// True only for a native `.exe` path outside `Microsoft\WindowsApps` (Store reparse stubs).
    static func isSafeWindowsExecutable(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let normalized = trimmed.replacingOccurrences(of: "/", with: "\\").lowercased()
        guard normalized.hasSuffix(".exe") else { return false }
        if normalized.contains("\\microsoft\\windowsapps\\") { return false }
        return true
    }

    /// Ordered candidate paths for `gog.exe` on Windows: explicit env override, app directory, `PATH`, and common install dirs.
    static func windowsGogCandidates(environment: [String: String], executableDirectory: String?) -> [String] {
        func env(_ key: String) -> String? {
            if let exact = environment[key], !exact.isEmpty { return exact }
            let target = key.lowercased()
            return environment.first { $0.key.lowercased() == target && !$0.value.isEmpty }?.value
        }
        func join(_ dir: String, _ parts: String...) -> String {
            var base = dir.trimmingCharacters(in: .whitespacesAndNewlines)
            if base.hasPrefix("\""), base.hasSuffix("\""), base.count >= 2 {
                base = String(base.dropFirst().dropLast())
            }
            base = base.replacingOccurrences(of: "/", with: "\\")
            while base.hasSuffix("\\") && base.count > 3 { base.removeLast() }
            return ([base] + parts).joined(separator: "\\")
        }

        var candidates: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isSafeWindowsExecutable(trimmed) else { return }
            let key = trimmed.replacingOccurrences(of: "/", with: "\\").lowercased()
            if seen.insert(key).inserted { candidates.append(trimmed) }
        }

        if let override = env("WOOZY_GOG_PATH") {
            let cleaned = override.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\""))
            add(cleaned)
        }
        if let appDir = executableDirectory, !appDir.isEmpty {
            let normalizedDir: String
            if appDir.count >= 3, appDir.first == "/", appDir.dropFirst().first?.isASCII == true,
               appDir.dropFirst().first?.isLetter == true, appDir.dropFirst(2).first == ":" {
                normalizedDir = String(appDir.dropFirst())
            } else {
                normalizedDir = appDir
            }
            add(join(normalizedDir, "gog.exe"))
        }
        if let pathEnv = env("PATH") {
            for rawDir in pathEnv.split(separator: ";") {
                let dir = rawDir.trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
                guard !dir.isEmpty else { continue }
                add(join(dir, "gog.exe"))
            }
        }
        if let localAppData = env("LOCALAPPDATA") {
            add(join(localAppData, "Programs", "gog", "gog.exe"))
            add(join(localAppData, "Microsoft", "WinGet", "Links", "gog.exe"))
        }
        if let userProfile = env("USERPROFILE") {
            add(join(userProfile, "scoop", "shims", "gog.exe"))
            add(join(userProfile, "go", "bin", "gog.exe"))
            add(join(userProfile, ".local", "bin", "gog.exe"))
        }
        if let programData = env("ProgramData") {
            add(join(programData, "chocolatey", "bin", "gog.exe"))
        }
        if let programFiles = env("ProgramFiles") {
            add(join(programFiles, "gog", "gog.exe"))
        }
        return candidates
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
            let colorIndex = GmailJSON.int(entry["colorIndex"]) ?? index
            accounts.append(MailAccount(email: email, kind: .gmail, label: finalLabel, colorIndex: colorIndex))
        }
        return accounts
    }

    /// True when the account is recorded as `"auth": "oauth"` in `accounts.json` or has a stored native Google OAuth
    /// token in the OS credential store (checked via attribute-only enumeration so it never decrypts secrets or triggers
    /// Keychain password prompts).
    public static func isNative(_ email: String, home: URL, tokenStore: GoogleTokenStore = PlatformGoogleTokenStore()) -> Bool {
        let key = email.lowercased()
        if nativeAccounts(home: home).contains(where: { $0.id == key }) {
            return true
        }
        return tokenStore.signedInEmails().contains(key)
    }

    /// Reads emails explicitly marked `"hidden": true` in `accounts.json`.
    static func hiddenEmails(home: URL) -> Set<String> {
        let url = home.appendingPathComponent("accounts.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = (root["gmail"] as? [String: Any])?["accounts"] as? [[String: Any]] else {
            return []
        }
        var hidden = Set<String>()
        for entry in entries {
            guard let email = (entry["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !email.isEmpty else { continue }
            if GmailJSON.bool(entry["hidden"]) == true {
                hidden.insert(email)
            }
        }
        return hidden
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
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try GmailAtomicFile.write(data, to: url, privatePermissions: true)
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
        try GmailAtomicFile.write(encoded, to: url, privatePermissions: true)
    }

    /// Structured result separating native OAuth Gmail accounts from legacy `gog` accounts so callers can preserve
    /// previously known `gog` accounts when `gog` transiently fails even if native accounts are also present.
    public struct DiscoveryResult: Hashable, Sendable {
        public var native: [MailAccount]
        /// `nil` when `gog` could not be queried (failed/timed out or unavailable); non-nil when `gog auth list` succeeded.
        public var gog: [MailAccount]?

        public init(native: [MailAccount], gog: [MailAccount]?) {
            self.native = native
            self.gog = gog
        }

        /// Merges native accounts with either fresh `gog` accounts or previously known fallback Gmail accounts.
        public func merged(fallbackGog: [MailAccount] = []) -> [MailAccount] {
            var combined = native
            var seen = Set(native.map(\.id))
            let secondary = gog ?? fallbackGog.filter { $0.kind == .gmail }
            for account in secondary {
                guard seen.insert(account.id).inserted else { continue }
                let index = combined.count
                combined.append(MailAccount(
                    email: account.email,
                    kind: .gmail,
                    label: account.label.isEmpty ? (index == 0 ? "Personal" : "Gmail \(index + 1)") : account.label,
                    colorIndex: index
                ))
            }
            return combined
        }
    }

    /// Discovers native OAuth accounts (from `accounts.json` + attribute-only `tokenStore.signedInEmails()` when `home != nil`)
    /// and legacy `gog` accounts separately.
    public static func listDetailed(
        home: URL? = nil,
        tokenStore: GoogleTokenStore = PlatformGoogleTokenStore(),
        runner: CommandRunning = ProcessRunner()
    ) async -> DiscoveryResult {
        var native: [MailAccount] = []
        var seen = Set<String>()

        if let home {
            for account in nativeAccounts(home: home) {
                if seen.insert(account.id).inserted {
                    native.append(account)
                }
            }
            let hidden = hiddenEmails(home: home)
            for email in tokenStore.signedInEmails() {
                let key = email.lowercased()
                guard !hidden.contains(key), seen.insert(key).inserted else { continue }
                let index = native.count
                native.append(MailAccount(
                    email: email,
                    kind: .gmail,
                    label: index == 0 ? "Personal" : "Gmail \(index + 1)",
                    colorIndex: index
                ))
            }
        }

        let gogResult = await listGog(runner: runner)
        return DiscoveryResult(native: native, gog: gogResult)
    }

    /// Returns native OAuth accounts merged with any legacy `gog` accounts.
    /// Returns nil only when `home` has no native accounts AND `gog` could not be asked (preserving existing reload behavior).
    public static func list(
        home: URL? = nil,
        tokenStore: GoogleTokenStore = PlatformGoogleTokenStore(),
        runner: CommandRunning = ProcessRunner()
    ) async -> [MailAccount]? {
        let detailed = await listDetailed(home: home, tokenStore: tokenStore, runner: runner)
        if detailed.gog != nil {
            return detailed.merged()
        }
        // gog isn't installed or failed: if we have native accounts (or home was provided and gog isn't installed), return native list.
        if !detailed.native.isEmpty { return detailed.native }
        if home != nil, Self.resolveGogPath() == nil { return [] }
        return nil
    }

    private static func listGog(runner: CommandRunning) async -> [MailAccount]? {
        let found = Self.resolveGogPath()
        // When `gog` is simply not installed on this machine, return an empty list (not `nil`) so callers do not
        // confuse absence of `gog` with a transient `gog` failure and resurrect removed native Gmail accounts.
        if found == nil, runner is ProcessRunner { return [] }
        let gog = found ?? Self.defaultGogPath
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
