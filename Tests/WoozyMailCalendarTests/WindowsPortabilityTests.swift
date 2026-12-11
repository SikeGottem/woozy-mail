// Tests Windows portability in WoozyMailCalendar: safe .exe-only gog lookup and boolean-safe reminder minute parsing.
import Foundation
import Testing
@testable import WoozyMailCalendar

@Suite("Calendar Windows portability")
struct CalendarWindowsPortabilityTests {
    @Test func locatorAcceptsOnlyNativeExeOutsideWindowsApps() {
        #expect(GogCalendarLocator.isSafeWindowsExecutable(#"C:\Program Files\gog\gog.exe"#))
        #expect(!GogCalendarLocator.isSafeWindowsExecutable(#"C:\tools\gog.cmd"#))
        #expect(!GogCalendarLocator.isSafeWindowsExecutable(#"C:\tools\gog.bat"#))
        #expect(!GogCalendarLocator.isSafeWindowsExecutable(#"C:\Users\ethan\AppData\Local\Microsoft\WindowsApps\gog.exe"#))

        let candidates = GogCalendarLocator.windowsGogCandidates(
            environment: [
                "WOOZY_GOG_PATH": #"C:\bad\gog.bat"#,
                "Path": #""C:\Bin";C:\Users\ethan\AppData\Local\Microsoft\WindowsApps"#,
                "USERPROFILE": #"C:\Users\ethan"#,
            ],
            executableDirectory: "/C:/App"
        )
        #expect(candidates.contains(#"C:\App\gog.exe"#))
        #expect(candidates.contains(#"C:\Bin\gog.exe"#))
        #expect(candidates.contains(#"C:\Users\ethan\scoop\shims\gog.exe"#))
        #expect(!candidates.contains { $0.lowercased().hasSuffix(".bat") })
        #expect(!candidates.contains { $0.lowercased().contains("windowsapps") })
    }

    @Test func alertMinutesIgnoresBooleanValues() throws {
        let data = Data(#"{"reminders":{"useDefault":false,"overrides":[{"method":"popup","minutes":true},{"method":"popup","minutes":15}]}}"#.utf8)
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(GogCalendarSource.alertMinutes(obj) == 15)
    }
}
