// Finds the Gmail accounts gog is signed in to by reading "gog auth list".
import Foundation
import WoozyMailCore

public enum GmailAccounts {
    /// Accounts from `gog auth list` (tab-separated: email, client, services, date, method) whose services include gmail.
    /// The first is labelled "Personal", then "Gmail 2", "Gmail 3"...; colorIndex counts up from 0.
    /// Returns [] when gog is missing or signed out; the caller shows that as "no accounts".
    public static func discover(runner: CommandRunning = ProcessRunner()) async -> [MailAccount] {
        await list(runner: runner) ?? []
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

    /// The same, but nil when gog could not be asked (missing, failed, timed out), so a reload can tell "signed out of
    /// everything" from "couldn't tell" and keep the accounts it already had.
    public static func list(runner: CommandRunning = ProcessRunner()) async -> [MailAccount]? {
        let gog = Self.resolveGogPath() ?? Self.defaultGogPath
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
