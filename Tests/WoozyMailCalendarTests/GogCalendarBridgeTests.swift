// Checks the calendar bridge: exact gog arguments for timed and all-day events, Sydney offsets, reply parsing, failures, bad input and undo, all with a fake runner.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailCalendar

private final class FakeRunner: CommandRunning, @unchecked Sendable {
    struct Call { var executable: String; var arguments: [String] }
    private let lock = NSLock()
    private var _calls: [Call] = []
    private let handler: @Sendable ([String]) -> ShellResult
    init(_ handler: @escaping @Sendable ([String]) -> ShellResult) { self.handler = handler }
    var calls: [Call] { lock.withLock { _calls } }
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { _calls.append(Call(executable: executable, arguments: arguments)) }
        return handler(arguments)
    }
}

private let okReply = ShellResult(status: 0, stdout: #"{"id":"abc123","htmlLink":"https://www.google.com/calendar/event?eid=abc"}"#, stderr: "")
private let account = "me@example.test"

private func bridge(_ runner: FakeRunner, gog: String? = "/fake/gog") -> GogCalendarBridge { GogCalendarBridge(runner: runner, gogPath: gog) }
private func new(_ event: BriefEvent, notes: String = "") -> NewEvent { NewEvent(event: event, accountEmail: account, notes: notes) }
private func event(_ title: String = "Site walk", date: String = "2026-12-01", time: String? = "10:30", end: String? = nil, place: String? = nil) -> BriefEvent {
    BriefEvent(title: title, date: date, time: time, endTime: end, place: place, quote: "q")
}
private func args(_ runner: FakeRunner) -> [String] { runner.calls.first?.arguments ?? [] }
private let base = ["calendar", "create", "primary", "--account=me@example.test", "--json", "--no-input", "--send-updates=none"]

@Test func summerEventUsesPlus11AndOneHour() async throws {
    let runner = FakeRunner { _ in okReply }
    let created = try await bridge(runner).addEvent(new(event()))
    #expect(runner.calls.first?.executable == "/fake/gog")
    #expect(args(runner) == base + ["--summary=Site walk", "--from=2026-12-01T10:30:00+11:00", "--to=2026-12-01T11:30:00+11:00"])
    #expect(created == CreatedEvent(id: "abc123", calendarID: "primary", accountEmail: account, webURL: URL(string: "https://www.google.com/calendar/event?eid=abc")))
}

@Test func winterEventUsesPlus10() async throws {
    let runner = FakeRunner { _ in okReply }
    _ = try await bridge(runner).addEvent(new(event(date: "2026-06-15")))
    #expect(args(runner) == base + ["--summary=Site walk", "--from=2026-06-15T10:30:00+10:00", "--to=2026-06-15T11:30:00+10:00"])
}

@Test func endTimeIsUsedWhenLater() async throws {
    let runner = FakeRunner { _ in okReply }
    _ = try await bridge(runner).addEvent(new(event(end: "12:15")))
    #expect(args(runner).suffix(2) == ["--from=2026-12-01T10:30:00+11:00", "--to=2026-12-01T12:15:00+11:00"])
}

@Test func endTimeBeforeStartFallsBackToOneHour() async throws {
    let runner = FakeRunner { _ in okReply }
    _ = try await bridge(runner).addEvent(new(event(end: "09:00")))
    #expect(args(runner).suffix(1) == ["--to=2026-12-01T11:30:00+11:00"])
}

@Test func lateStartRollsOverMidnight() async throws {
    let runner = FakeRunner { _ in okReply }
    _ = try await bridge(runner).addEvent(new(event(date: "2026-12-31", time: "23:30")))
    #expect(args(runner).suffix(2) == ["--from=2026-12-31T23:30:00+11:00", "--to=2027-01-01T00:30:00+11:00"])
}

@Test func allDayEventEndsTheNextDay() async throws {
    let runner = FakeRunner { _ in okReply }
    _ = try await bridge(runner).addEvent(new(event(date: "2026-12-31", time: nil)))
    #expect(args(runner) == base + ["--summary=Site walk", "--all-day", "--from=2026-12-31", "--to=2027-01-01"])
}

@Test func titleStartingWithDashesStaysOneFlagValue() async throws {
    let runner = FakeRunner { _ in okReply }
    _ = try await bridge(runner).addEvent(new(event("--force\nrm -rf", place: "-x Room 4\tLevel 2"), notes: "--attendees=a@b.test"))
    let a = args(runner)
    #expect(a.contains("--summary=--force rm -rf"))
    #expect(a.contains("--location=-x Room 4 Level 2"))
    #expect(a.contains("--description=--attendees=a@b.test"))
    #expect(!a.contains { $0.hasPrefix("--attendees") })
}

@Test func optionalFieldsAreLeftOutWhenEmpty() async throws {
    let runner = FakeRunner { _ in okReply }
    _ = try await bridge(runner).addEvent(new(event(place: "  "), notes: "  \n"))
    #expect(!args(runner).contains { $0.hasPrefix("--location") || $0.hasPrefix("--description") })
}

@Test func longTextIsCapped() async throws {
    let runner = FakeRunner { _ in okReply }
    _ = try await bridge(runner).addEvent(new(event(String(repeating: "t", count: 500), place: String(repeating: "p", count: 900)), notes: String(repeating: "n", count: 5000)))
    let a = args(runner)
    #expect(a.first { $0.hasPrefix("--summary=") }?.count == 10 + 200)
    #expect(a.first { $0.hasPrefix("--location=") }?.count == 11 + 300)
    #expect(a.first { $0.hasPrefix("--description=") }?.count == 14 + 2000)
}

@Test func replyWithEventObjectIsParsed() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"event":{"id":"zz9","htmlLink":"https://calendar.google.com/e/zz9"}}"#, stderr: "") }
    let created = try await bridge(runner).addEvent(new(event()))
    #expect(created.id == "zz9")
    #expect(created.webURL?.absoluteString == "https://calendar.google.com/e/zz9")
}

@Test func replyWithIdButNoLinkStillWorks() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"id":"only"}"#, stderr: "") }
    let created = try await bridge(runner).addEvent(new(event()))
    #expect(created.id == "only" && created.webURL == nil)
}

@Test func replyWithNoIdAsksToCheckTheCalendar() async {
    for out in ["", "not json", #"{"ok":true}"#, #"{"id":"  "}"#] {
        let runner = FakeRunner { _ in ShellResult(status: 0, stdout: out, stderr: "") }
        do { _ = try await bridge(runner).addEvent(new(event())); Issue.record("should have thrown") }
        catch { #expect((error as? MailError)?.message.contains("check your calendar") == true) }
    }
}

@Test func failingCommandSurfacesLastErrorLine() async {
    let runner = FakeRunner { _ in ShellResult(status: 1, stdout: "", stderr: "warming up\nerror: token expired\n\n") }
    do { _ = try await bridge(runner).addEvent(new(event())); Issue.record("should have thrown") }
    catch { #expect((error as? MailError)?.message == "Couldn't add the event to your calendar: error: token expired") }
}

@Test func missingGogIsSaidPlainly() async {
    let runner = FakeRunner { _ in okReply }
    do { _ = try await bridge(runner, gog: nil).addEvent(new(event())); Issue.record("should have thrown") }
    catch { #expect((error as? MailError)?.message.contains("isn't installed") == true) }
    #expect(runner.calls.isEmpty)
}

@Test func badInputIsRefusedBeforeRunning() async {
    let bad: [BriefEvent] = [
        event(date: "2026-02-30"), event(date: "2026-13-01"), event(date: "tomorrow"), event(date: "2026-1-5"),
        event(time: "25:00"), event(time: "10:75"), event(time: "9:30"), event(end: "10:99"),
        event(date: "2026-10-04", time: "02:30"),  // daylight saving skips 02:00 to 03:00
        event("   \n "),
    ]
    for e in bad {
        let runner = FakeRunner { _ in okReply }
        do { _ = try await bridge(runner).addEvent(new(e)); Issue.record("should have thrown for \(e)") }
        catch { #expect(error is MailError) }
        #expect(runner.calls.isEmpty)
    }
}

@Test func removeEventRunsDeleteWithoutPrompting() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"deleted":true}"#, stderr: "") }
    try await bridge(runner).removeEvent(CreatedEvent(id: "abc123", calendarID: "primary", accountEmail: account))
    #expect(args(runner) == ["calendar", "delete", "--account=me@example.test", "--force", "--no-input", "--json", "--", "primary", "abc123"])
}

@Test func removeEventFailureIsPlain() async {
    let runner = FakeRunner { _ in ShellResult(status: 1, stdout: "", stderr: "not found") }
    do { try await bridge(runner).removeEvent(CreatedEvent(id: "x", calendarID: "primary", accountEmail: account)); Issue.record("should have thrown") }
    catch { #expect((error as? MailError)?.message == "Couldn't take the event off your calendar: not found") }
}
