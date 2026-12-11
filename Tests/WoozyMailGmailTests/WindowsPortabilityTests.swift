// Tests Windows portability in WoozyMailGmail: safe .exe-only gog discovery, Windows path normalization, Winsock error mapping, chunked Google Credential Manager token storage, JSON type guards, and atomic writes.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

@Suite("Gmail Windows portability")
struct GmailWindowsPortabilityTests {
    private final class FakeVault {
        var entries: [String: [UInt8]] = [:]
        var writeOrder: [String] = []

        func read(_ target: String) -> [UInt8]? {
            entries[target]
        }

        func write(_ target: String, _ bytes: [UInt8]) {
            writeOrder.append(target)
            entries[target] = bytes
        }

        func delete(_ target: String) -> Bool {
            entries.removeValue(forKey: target) != nil
        }
    }

    @Test func safeWindowsExecutableAcceptsExeAndRefusesScriptsAndStoreStubs() {
        #expect(GmailAccounts.isSafeWindowsExecutable(#"C:\Program Files\gog\gog.exe"#))
        #expect(GmailAccounts.isSafeWindowsExecutable(#"C:/Users/ethan/go/bin/GOG.EXE"#))
        #expect(!GmailAccounts.isSafeWindowsExecutable(#"C:\tools\gog.bat"#))
        #expect(!GmailAccounts.isSafeWindowsExecutable(#"C:\tools\gog.cmd"#))
        #expect(!GmailAccounts.isSafeWindowsExecutable(#"C:\tools\gog.ps1"#))
        #expect(!GmailAccounts.isSafeWindowsExecutable(#"C:\tools\gog"#))
        #expect(!GmailAccounts.isSafeWindowsExecutable(#"C:\Users\ethan\AppData\Local\Microsoft\WindowsApps\gog.exe"#))
        #expect(!GmailAccounts.isSafeWindowsExecutable(""))
    }

    @Test func windowsGogCandidatesScanOverrideAppDirMixedCasePathAndCommonDirs() {
        let env = [
            "WOOZY_GOG_PATH": #""D:\Custom\gog.exe""#,
            "Path": #""C:\Tools";C:\Users\ethan\AppData\Local\Microsoft\WindowsApps;C:\Users\ethan\bin\"#,
            "LOCALAPPDATA": #"C:\Users\ethan\AppData\Local"#,
            "USERPROFILE": #"C:\Users\ethan"#,
            "ProgramData": #"C:\ProgramData"#,
            "ProgramFiles": #"C:\Program Files"#,
        ]
        let candidates = GmailAccounts.windowsGogCandidates(environment: env, executableDirectory: "/C:/Program Files/WoozyMail")
        #expect(candidates.first == #"D:\Custom\gog.exe"#)
        #expect(candidates.contains(#"C:\Program Files\WoozyMail\gog.exe"#))
        #expect(candidates.contains(#"C:\Tools\gog.exe"#))
        #expect(candidates.contains(#"C:\Users\ethan\bin\gog.exe"#))
        #expect(candidates.contains(#"C:\Users\ethan\AppData\Local\Microsoft\WinGet\Links\gog.exe"#))
        #expect(candidates.contains(#"C:\Users\ethan\scoop\shims\gog.exe"#))
        #expect(candidates.contains(#"C:\Users\ethan\go\bin\gog.exe"#))
        #expect(candidates.contains(#"C:\ProgramData\chocolatey\bin\gog.exe"#))
        #expect(!candidates.contains { $0.lowercased().contains("windowsapps") })

        // A .cmd override is refused so cmd.exe can never be invoked implicitly.
        let unsafeCandidates = GmailAccounts.windowsGogCandidates(
            environment: ["WOOZY_GOG_PATH": #"C:\evil\gog.cmd"#],
            executableDirectory: nil
        )
        #expect(unsafeCandidates.isEmpty)
    }

    @Test func normalizeWindowsPathStripsLeadingDriveSlashAndUsesBackslashes() {
        #expect(GmailGogProvider.normalizeWindowsPath("/C:/Users/ethan/a b.pdf") == #"C:\Users\ethan\a b.pdf"#)
        #expect(GmailGogProvider.normalizeWindowsPath("/d:/mail/--to=x.png") == #"d:\mail\--to=x.png"#)
        #expect(GmailGogProvider.normalizeWindowsPath(#"C:\Users\ethan\doc.pdf"#) == #"C:\Users\ethan\doc.pdf"#)
    }

    @Test(arguments: [
        "read tcp 10.0.0.2:51234->142.250.70.202:443: wsarecv: An existing connection was forcibly closed.",
        "write tcp: wsasend: An established connection was aborted.",
        "dial tcp 142.250.70.202:443: connectex: A socket operation was attempted to an unreachable network.",
    ])
    func windowsGoNetworkErrorsMapToFriendlyOfflineMessage(_ stderr: String) {
        let account = MailAccount(email: "user@example.test", kind: .gmail, label: "Personal", colorIndex: 0)
        let err = GmailGogProvider.error(from: ShellResult(status: 1, stdout: "", stderr: stderr), account: account)
        #expect(err.message == "Could not reach Gmail. Check the internet connection.")
    }

    @Test func cooldownBackoffMatchesExpectedScheduleWithoutOverflow() {
        #expect(GmailSyncState.cooldown(strikes: 1) == 60)
        #expect(GmailSyncState.cooldown(strikes: 2) == 120)
        #expect(GmailSyncState.cooldown(strikes: 3) == 240)
        #expect(GmailSyncState.cooldown(strikes: 4) == 480)
        #expect(GmailSyncState.cooldown(strikes: 5) == 900)
        #expect(GmailSyncState.cooldown(strikes: 100) == 900)
    }

    // MARK: - Chunked Google Token Store (Windows Credential Manager)

    @Test func googleTokenShortAndExactLimitStoreDirectly() throws {
        let vault = FakeVault()
        let base = GoogleCredentialChunking.targetName(service: "com.woozy.mail.google", email: "Ethan@Gmail.COM")
        #expect(base == "com.woozy.mail.google:ethan@gmail.com")

        try GoogleCredentialChunking.write(token: "1//0gShortRefreshToken", baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(Array(vault.entries.keys) == [base])
        #expect(try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read) == "1//0gShortRefreshToken")

        let exactLimit = String(repeating: "G", count: GoogleCredentialChunking.singleEntryLimit)
        try GoogleCredentialChunking.write(token: exactLimit, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(Array(vault.entries.keys) == [base])
        #expect(try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read) == exactLimit)
    }

    @Test func googleTokenOver2560BytesChunksCrashSafelyAndCleansUpTrailingChunks() throws {
        let vault = FakeVault()
        let base = GoogleCredentialChunking.targetName(service: "com.woozy.mail.google", email: "ethan@gmail.com")
        // Simulate a large OAuth JSON payload exceeding Windows Credential Manager's 2560-byte blob cap.
        let largePayload = #"{"refresh_token":""# + String(repeating: "R", count: 2048) + String(repeating: "T", count: 2048) + #"","scope":"gmail calendar"}"#
        #expect(largePayload.utf8.count > GoogleCredentialChunking.singleEntryLimit)

        try GoogleCredentialChunking.write(token: largePayload, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        // Chunks #1..#3 MUST be committed before the base manifest so a crash never produces a torn write.
        #expect(vault.writeOrder == ["\(base)#1", "\(base)#2", "\(base)#3", base])
        #expect(vault.entries[base] == Array("WZM1:3".utf8))
        #expect(try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read) == largePayload)

        // Shrinking to 2 chunks removes stale #3.
        let medium = String(repeating: "M", count: 3100)
        try GoogleCredentialChunking.write(token: medium, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(vault.entries["\(base)#3"] == nil)
        #expect(vault.entries[base] == Array("WZM1:2".utf8))
        #expect(try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read) == medium)

        // Shrinking to a single-entry token removes all stale chunks.
        try GoogleCredentialChunking.write(token: "1//tiny", baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(Array(vault.entries.keys) == [base])
        #expect(try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read) == "1//tiny")

        // Remove cleans up base + chunks and is idempotent.
        try GoogleCredentialChunking.write(token: largePayload, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        try GoogleCredentialChunking.remove(baseTarget: base, deleteEntry: vault.delete)
        #expect(vault.entries.isEmpty)
        try GoogleCredentialChunking.remove(baseTarget: base, deleteEntry: vault.delete)
        #expect(try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read) == nil)
    }

    @Test func googleTokenStartingWithManifestPrefixEscapesSafely() throws {
        let vault = FakeVault()
        let base = GoogleCredentialChunking.targetName(service: "com.woozy.mail.google", email: "user@gmail.com")
        let tricky = "WZM1:42-actual-google-token"

        try GoogleCredentialChunking.write(token: tricky, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(vault.entries[base] == Array("WZM1:1".utf8))
        #expect(try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read) == tricky)
    }

    @Test func googleTokenCorruptionMissingChunksInvalidUTF8AndOversizeNeverLeakSecrets() throws {
        let vault = FakeVault()
        let base = GoogleCredentialChunking.targetName(service: "com.woozy.mail.google", email: "private@gmail.com")
        let sentinel = "SUPER-SECRET-GOOGLE-REFRESH-TOKEN"
        let large = sentinel + String(repeating: "X", count: 3000)

        // Missing chunk #2.
        try GoogleCredentialChunking.write(token: large, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        vault.entries.removeValue(forKey: "\(base)#2")
        do {
            _ = try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read)
            Issue.record("expected missing chunk error")
        } catch let error as MailError {
            #expect(!error.message.contains(sentinel))
            #expect(!error.message.contains("private@gmail.com"))
        }

        // Damaged manifest count (out of range / zero / non-numeric).
        for badManifest in ["WZM1:999", "WZM1:0", "WZM1:notanumber"] {
            vault.entries[base] = Array(badManifest.utf8)
            do {
                _ = try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read)
                Issue.record("expected damaged manifest error for \(badManifest)")
            } catch let error as MailError {
                #expect(!error.message.contains("private@gmail.com"))
            }
        }

        // Corrupted invalid UTF-8 bytes in single entry.
        vault.entries[base] = [0xFF, 0xFE, 0x80]
        do {
            _ = try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read)
            Issue.record("expected invalid UTF-8 corruption error")
        } catch let error as MailError {
            #expect(!error.message.contains("private@gmail.com"))
        }

        // Corrupted invalid UTF-8 bytes in chunked entry.
        vault.entries[base] = Array("WZM1:1".utf8)
        vault.entries["\(base)#1"] = [0xC0, 0xAF, 0xFF]
        do {
            _ = try GoogleCredentialChunking.read(baseTarget: base, readEntry: vault.read)
            Issue.record("expected invalid UTF-8 chunk corruption error")
        } catch let error as MailError {
            #expect(!error.message.contains("private@gmail.com"))
        }

        // Oversized payload exceeding maxChunks * chunkSize.
        let tooBig = sentinel + String(repeating: "Z", count: GoogleCredentialChunking.chunkSize * GoogleCredentialChunking.maxChunks)
        do {
            try GoogleCredentialChunking.write(token: tooBig, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
            Issue.record("expected oversized token error")
        } catch let error as MailError {
            #expect(!error.message.contains(sentinel))
            #expect(!error.message.contains("private@gmail.com"))
        }
    }

    @Test func extractSignedInEmailsFiltersChunksAndOtherServices() {
        let targets = [
            "com.woozy.mail.google:zeta@gmail.com",
            "com.woozy.mail.google:zeta@gmail.com#1",
            "com.woozy.mail.google:zeta@gmail.com#2",
            "com.woozy.mail.google:Alpha@Gmail.com",
            "com.woozy.mail.google:alpha@gmail.com",
            "com.woozy.mail.google-gemini:gemini@gmail.com",
            "com.woozy.mail.outlook:work@example.edu",
            "com.woozy.mail.google:not-an-email",
        ]
        #expect(
            GoogleCredentialChunking.extractSignedInEmails(service: "com.woozy.mail.google", targetNames: targets)
            == ["alpha@gmail.com", "zeta@gmail.com"]
        )
        #expect(
            GoogleCredentialChunking.extractSignedInEmails(service: "com.woozy.mail.google-gemini", targetNames: targets)
            == ["gemini@gmail.com"]
        )
    }

    @Test func wipeBytesZeroesMemoryAndPlatformGoogleTokenStoreResolves() {
        var bytes = Array("google-secret-refresh".utf8)
        GoogleCredentialChunking.wipeBytes(&bytes)
        #expect(bytes.allSatisfy { $0 == 0 })

        let store: any GoogleTokenStore = PlatformGoogleTokenStore(service: "com.woozy.mail.google.tests")
        #expect(type(of: store) == PlatformGoogleTokenStore.self)
        #if canImport(Security)
        #expect(store is KeychainGoogleTokenStore)
        #elseif os(Windows)
        #expect(store is WindowsCredentialGoogleTokenStore)
        #endif
    }

    // MARK: - JSON Bridging Safety & Atomic File Writes

    @Test func gmailJSONGuardsBoolVsNumberBridging() throws {
        let data = Data(#"{"boolTrue":true,"boolFalse":false,"numZero":0,"numOne":1,"numFive":5}"#.utf8)
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(GmailJSON.int(obj["boolTrue"]) == nil)
        #expect(GmailJSON.int(obj["boolFalse"]) == nil)
        #expect(GmailJSON.int(obj["numZero"]) == 0)
        #expect(GmailJSON.int(obj["numOne"]) == 1)
        #expect(GmailJSON.int(obj["numFive"]) == 5)

        #expect(GmailJSON.bool(obj["boolTrue"]) == true)
        #expect(GmailJSON.bool(obj["boolFalse"]) == false)
        #expect(GmailJSON.bool(obj["numZero"]) == nil)
        #expect(GmailJSON.bool(obj["numOne"]) == nil)
        #expect(GmailJSON.bool(obj["numFive"]) == nil)
    }

    @Test func nativeAccountsIgnoresBooleanColorIndexAndAtomicAddRemoveLeavesNoTempFiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-gmail-win-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let seed = """
        {"gmail":{"accounts":[{"email":"a@gmail.com","auth":"oauth","label":"Main","colorIndex":true},{"email":"b@gmail.com","auth":"oauth","colorIndex":4}]}}
        """
        try GmailAtomicFile.write(Data(seed.utf8), to: home.appendingPathComponent("accounts.json"), privatePermissions: true)

        let loaded = GmailAccounts.nativeAccounts(home: home)
        #expect(loaded.count == 2)
        #expect(loaded[0].colorIndex == 0) // boolean `true` ignored; falls back to index 0
        #expect(loaded[1].colorIndex == 4)

        try GmailAccounts.addNative("c@gmail.com", home: home)
        #expect(GmailAccounts.nativeAccounts(home: home).map(\.email) == ["a@gmail.com", "b@gmail.com", "c@gmail.com"])
        try GmailAccounts.removeNative("b@gmail.com", home: home)
        #expect(GmailAccounts.nativeAccounts(home: home).map(\.email) == ["a@gmail.com", "c@gmail.com"])

        let contents = try FileManager.default.contentsOfDirectory(atPath: home.nativeFilePath)
        #expect(contents == ["accounts.json"])
    }

    @Test func windowsGogCredentialsPathsResolveAppDataLocalAppDataAndUserProfile() {
        let paths = GoogleOAuthConfig.windowsGogCredentialsPaths(environment: [
            "appdata": #"C:\Users\ethan\AppData\Roaming\"#,
            "LOCALAPPDATA": #"C:/Users/ethan/AppData/Local"#,
            "USERPROFILE": #"C:\Users\ethan"#,
        ])
        #expect(paths == [
            #"C:\Users\ethan\AppData\Roaming\gogcli\credentials.json"#,
            #"C:\Users\ethan\AppData\Local\gogcli\credentials.json"#,
        ])
    }
}
