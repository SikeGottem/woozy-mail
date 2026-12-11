// Tests Windows portability in WoozyMailGmail: safe .exe-only gog discovery, Windows path normalization, Winsock error mapping, and overflow-safe cooldown backoff.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

@Suite("Gmail Windows portability")
struct GmailWindowsPortabilityTests {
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
}
