// Tests Windows portability in WoozyMailCalendar: safe .exe-only gog lookup and Bool/NSNumber-safe calendar & event JSON parsing.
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

    @Test func alertMinutesIgnoresBooleanValuesAndNumericUseDefault() throws {
        let data = Data(#"{"reminders":{"useDefault":false,"overrides":[{"method":"popup","minutes":true},{"method":"popup","minutes":15}]}}"#.utf8)
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(GogCalendarSource.alertMinutes(obj) == 15)

        // Numeric `useDefault: 1` must NOT be misread as Bool `true` on Windows.
        let numericDefault = Data(#"{"reminders":{"useDefault":1,"overrides":[{"method":"popup","minutes":10}]}}"#.utf8)
        let obj2 = try #require(try JSONSerialization.jsonObject(with: numericDefault) as? [String: Any])
        #expect(GogCalendarSource.alertMinutes(obj2) == 10)
    }

    @Test func jsonBoolGuardsAgainstNSNumberZeroAndOne() throws {
        let data = Data(#"{"t":true,"f":false,"zero":0,"one":1}"#.utf8)
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(GogCalendarSource.jsonBool(obj["t"]) == true)
        #expect(GogCalendarSource.jsonBool(obj["f"]) == false)
        #expect(GogCalendarSource.jsonBool(obj["zero"]) == nil)
        #expect(GogCalendarSource.jsonBool(obj["one"]) == nil)
        #expect(GogCalendarSource.jsonBool(NSNumber(value: 1)) == nil)
        #expect(GogCalendarSource.jsonBool(NSNumber(value: 0)) == nil)
    }

    @Test func parseCalendarAndEventIgnoreNumericFieldsForBooleanFlags() throws {
        let calData = Data(#"{"id":"team@group.calendar.google.com","summary":"Team","accessRole":"reader","primary":1,"selected":1}"#.utf8)
        let calObj = try #require(try JSONSerialization.jsonObject(with: calData) as? [String: Any])
        let cal = try #require(GogCalendarSource.parseCalendar(calObj, account: "ethan@gmail.com"))
        #expect(!cal.isPrimary)
        #expect(!cal.isSelected)

        let evData = Data(#"{"id":"ev-bool","summary":"Sync","start":{"dateTime":"2026-12-12T08:00:00+11:00"},"end":{"dateTime":"2026-12-12T09:00:00+11:00"},"attendees":[{"email":"other@example.com","self":1,"responseStatus":"declined"},{"email":"ethan@gmail.com","self":true,"responseStatus":"accepted"}]}"#.utf8)
        let evObj = try #require(try JSONSerialization.jsonObject(with: evData) as? [String: Any])
        let ev = try #require(GogCalendarSource.parseEvent(evObj, calendar: "primary", account: "ethan@gmail.com"))
        #expect(ev.myResponse == "accepted")
        #expect(ev.guestCount == 1)
    }
}
