// Adds an event to Google Calendar, and takes it back out for Undo, by running the gog command-line tool with an argument array.
import Foundation
import WoozyMailCore

/// Google Calendar through `gog`, the same tool the Gmail provider uses. Nothing here runs except from an Add to calendar or Undo click.
/// It never passes attendees and always asks for no notifications, so nobody is ever invited or emailed.
public struct GogCalendarBridge: CalendarBridge {
    /// The calendar every event goes on: the account's main one.
    public static let calendarID = "primary"

    let runner: CommandRunning
    let gog: String?

    public init(runner: CommandRunning = ProcessRunner(), gogPath: String? = GogCalendarLocator.findGog()) {
        self.runner = runner
        self.gog = gogPath
    }

    public func addEvent(_ event: NewEvent) async throws -> CreatedEvent {
        let arguments = try Self.createArguments(event)
        let result = try await run(arguments, failure: "Couldn't add the event to your calendar")
        guard let found = Self.parseCreated(result.stdout) else {
            throw MailError("Google Calendar didn't say whether the event was added. It may be there, so check your calendar before trying again.")
        }
        return CreatedEvent(id: found.id, calendarID: Self.calendarID, accountEmail: event.accountEmail, webURL: found.url)
    }

    /// Runs only from Undo, straight after an event this app added.
    public func removeEvent(_ event: CreatedEvent) async throws {
        _ = try await run(Self.deleteArguments(event), failure: "Couldn't take the event off your calendar")
    }

    // MARK: - Arguments

    /// Values go as `--flag=value`, so text starting with a dash can never become a flag. No attendees, and `--send-updates=none`
    /// (gog's choices are all, externalOnly, none; its default is all) so Google sends no one a notification.
    static func createArguments(_ new: NewEvent) throws -> [String] {
        let event = new.event
        let account = new.accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty else { throw MailError("There's no Google account to add the event to.") }
        let title = oneLine(event.title, limit: 200)
        guard !title.isEmpty else { throw MailError("The event has no title, so it wasn't added.") }
        guard let day = Day(event.date) else { throw MailError("The event's date (\(oneLine(event.date, limit: 30))) isn't a real date, so it wasn't added.") }

        var arguments = ["calendar", "create", calendarID, "--account=\(account)", "--json", "--no-input", "--send-updates=none", "--summary=\(title)"]
        if let startText = event.time {
            guard let start = Clock(startText) else { throw MailError("The event's start time (\(oneLine(startText, limit: 20))) isn't a real time, so it wasn't added.") }
            guard let startDate = day.date(at: start) else { throw MailError("\(day.text) \(startText) isn't a time that exists here, so the event wasn't added.") }
            var endDate = startDate.addingTimeInterval(3600)
            if let endText = event.endTime?.trimmingCharacters(in: .whitespaces), !endText.isEmpty {
                guard let end = Clock(endText) else { throw MailError("The event's end time (\(oneLine(endText, limit: 20))) isn't a real time, so it wasn't added.") }
                if let sameDay = day.date(at: end), sameDay > startDate { endDate = sameDay }
            }
            arguments += ["--from=\(rfc3339(startDate))", "--to=\(rfc3339(endDate))"]
        } else {
            // gog says only "use date-only in --from/--to". Google's own all-day end is the day after the last day, so a one-day
            // event ends the next day.
            arguments += ["--all-day", "--from=\(day.text)", "--to=\(day.next().text)"]
        }
        if let place = event.place.map({ oneLine($0, limit: 300) }), !place.isEmpty { arguments.append("--location=\(place)") }
        let notes = String(new.notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        if !notes.isEmpty { arguments.append("--description=\(notes)") }
        return arguments
    }

    /// `--force` skips the delete confirmation and `--no-input` makes gog fail instead of ever waiting on a prompt. `--` keeps the ids
    /// from being read as flags.
    static func deleteArguments(_ event: CreatedEvent) -> [String] {
        ["calendar", "delete", "--account=\(event.accountEmail)", "--force", "--no-input", "--json", "--", event.calendarID, event.id]
    }

    // MARK: - Reading the reply

    /// The event id and web link from `{"id":…,"htmlLink":…}` or the same under an `event` object.
    static func parseCreated(_ stdout: String) -> (id: String, url: URL?)? {
        guard let data = stdout.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        for object in [top, top["event"] as? [String: Any]].compactMap({ $0 }) {
            guard let id = (object["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { continue }
            let link = (object["htmlLink"] as? String).flatMap { URL(string: $0) }
            return (id, link.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil })
        }
        return nil
    }

    // MARK: - Running

    private func run(_ arguments: [String], failure: String) async throws -> ShellResult {
        guard let gog else { throw MailError("The gog tool isn't installed, so Woozy Mail can't reach Google Calendar.") }
        let result: ShellResult
        do {
            result = try await runner.run(gog, arguments, stdin: nil, timeout: 60)
        } catch {
            Log.failure("calendar", "\(Log.verb(arguments)) did not finish", error)
            throw error
        }
        guard result.succeeded else {
            Log.failure("calendar", "\(Log.verb(arguments)) exited \(result.status)", MailError(GogCalendarBridge.lastLine(result.stderr) ?? "gog gave no reason"))
            let last = Self.lastLine(result.stderr) ?? Self.lastLine(result.stdout)
            throw MailError(last.map { "\(failure): \($0)" } ?? "\(failure). gog gave no reason.")
        }
        return result
    }

    static func lastLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }.map { oneLine($0, limit: 200) }
    }

    static func oneLine(_ text: String, limit: Int) -> String {
        let flat = text.split(whereSeparator: { $0.isNewline || $0 == "\t" }).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > limit ? String(flat.prefix(limit)) : flat
    }

    // MARK: - Dates

    /// "YYYY-MM-DD" that is a real day.
    struct Day {
        let year: Int, month: Int, day: Int
        init?(_ text: String) {
            let bits = text.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
            guard bits.count == 3, bits[0].count == 4, bits[1].count == 2, bits[2].count == 2,
                  bits.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
                  let y = Int(bits[0]), let m = Int(bits[1]), let d = Int(bits[2]) else { return nil }
            self.year = y; self.month = m; self.day = d
            guard let date = LocalTime.calendar.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
            let back = LocalTime.calendar.dateComponents([.year, .month, .day], from: date)
            guard back.year == y, back.month == m, back.day == d else { return nil }
        }
        var text: String { String(format: "%04d-%02d-%02d", year, month, day) }
        func next() -> Day {
            let date = LocalTime.calendar.date(from: DateComponents(year: year, month: month, day: day))!
            return Day(LocalTime.dayString(LocalTime.calendar.date(byAdding: .day, value: 1, to: date)!))!
        }
        /// The Sydney instant at this time, or nil when daylight saving skips that clock time.
        func date(at clock: Clock) -> Date? {
            guard let date = LocalTime.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: clock.hour, minute: clock.minute)) else { return nil }
            let back = LocalTime.calendar.dateComponents([.day, .hour, .minute], from: date)
            guard back.day == day, back.hour == clock.hour, back.minute == clock.minute else { return nil }
            return date
        }
    }

    /// "HH:MM" 24-hour that is a real time.
    struct Clock {
        let hour: Int, minute: Int
        init?(_ text: String) {
            let bits = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
            guard bits.count == 2, bits[0].count == 2, bits[1].count == 2,
                  bits.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
                  let h = Int(bits[0]), let m = Int(bits[1]), (0..<24).contains(h), (0..<60).contains(m) else { return nil }
            self.hour = h; self.minute = m
        }
    }

    /// "2026-12-01T10:30:00+11:00": the Sydney wall time with Sydney's offset on that date.
    static func rfc3339(_ date: Date) -> String {
        let p = LocalTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let offset = LocalTime.timeZone.secondsFromGMT(for: date)
        let sign = offset < 0 ? "-" : "+"
        let minutes = abs(offset) / 60
        return String(format: "%04d-%02d-%02dT%02d:%02d:00%@%02d:%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0, p.hour ?? 0, p.minute ?? 0, sign, minutes / 60, minutes % 60)
    }
}
