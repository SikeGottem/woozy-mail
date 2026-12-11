// Reads and changes the user's Google calendars and events by running the gog command-line tool with argument arrays, never a shell.
import Foundation
import WoozyMailCore

/// Google Calendar through `gog`, for one account. Reads only run when the calendar view asks. It never passes attendees, and the
/// create command always asks for no notifications, so nobody is invited or emailed by anything here.
public struct GogCalendarSource: CalendarSource {
    let accountEmail: String
    let runner: CommandRunning
    let gog: String?
    let readLimiter: CalendarConcurrencyLimiter

    /// The most pages read for one calendar.
    static let pageLimit = 20
    static let pageSize = 250
    static let maxConcurrentFetches = 4

    public init(accountEmail: String, runner: CommandRunning = ProcessRunner(), gogPath: String? = GogCalendarLocator.findGog()) {
        self.init(accountEmail: accountEmail, runner: runner, gogPath: gogPath,
                  readLimiter: CalendarConcurrencyLimiter(limit: Self.maxConcurrentFetches))
    }

    init(accountEmail: String, runner: CommandRunning = ProcessRunner(), gogPath: String? = GogCalendarLocator.findGog(),
         readLimiter: CalendarConcurrencyLimiter) {
        self.accountEmail = accountEmail
        self.runner = runner
        self.gog = gogPath
        self.readLimiter = readLimiter
    }

    // MARK: - CalendarSource

    public func calendars() async throws -> [CalendarInfo] {
        let account = try account()
        var found: [CalendarInfo] = []
        var token: String?
        for _ in 0..<Self.pageLimit {
            let arguments = Self.calendarsArguments(account: account, page: token)
            let result = try await readLimiter.withPermit {
                try await self.run(arguments, failure: "Couldn't read your list of calendars")
            }
            guard let object = Self.jsonObject(result.stdout) else { throw MailError("Google Calendar's list of calendars couldn't be read.") }
            let list = object["calendars"] as? [[String: Any]] ?? []
            found += list.compactMap { Self.parseCalendar($0, account: accountEmail) }
            token = Self.nextToken(object)
            if token == nil { break }
        }
        return found
    }

    public func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        try await fetchEvents(in: calendars, from: from, to: to).events
    }

    private struct SingleCalendarFetchResult: Sendable {
        let index: Int
        let calendar: CalendarInfo
        let events: [CalendarEvent]?
        let error: (any Error)?
    }

    public func fetchEvents(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> CalendarEventsBatch {
        let account = try account()
        guard !calendars.isEmpty else { return CalendarEventsBatch(events: [], succeededCalendarIDs: []) }
        var perCalendar: [[CalendarEvent]?] = Array(repeating: nil, count: calendars.count)
        var failures: [(index: Int, calendar: CalendarInfo, error: Error)] = []
        await withTaskGroup(of: SingleCalendarFetchResult.self) { group in
            for index in calendars.indices {
                let calendar = calendars[index]
                group.addTask { [index, calendar] in
                    do {
                        let found = try await self.events(in: calendar, account: account, from: from, to: to)
                        return SingleCalendarFetchResult(index: index, calendar: calendar, events: found, error: nil)
                    } catch {
                        return SingleCalendarFetchResult(index: index, calendar: calendar, events: nil, error: error)
                    }
                }
            }
            for await outcome in group {
                if let found = outcome.events {
                    perCalendar[outcome.index] = found
                } else if let error = outcome.error {
                    failures.append((outcome.index, outcome.calendar, error))
                }
            }
        }
        try Task.checkCancellation()

        // Retry any failed calendars once serially after a short pause so transient rate limits or OAuth refresh races self-heal.
        if !failures.isEmpty {
            let toRetry = failures.sorted(by: { $0.index < $1.index })
            failures = []
            try? await Task.sleep(for: .milliseconds(250))
            try Task.checkCancellation()
            for item in toRetry {
                do {
                    perCalendar[item.index] = try await self.events(in: item.calendar, account: account, from: from, to: to)
                } catch {
                    if error is CancellationError || Task.isCancelled { throw CancellationError() }
                    failures.append((item.index, item.calendar, error))
                }
            }
        }

        try Task.checkCancellation()
        if perCalendar.allSatisfy({ $0 == nil }), let firstError = failures.min(by: { $0.index < $1.index })?.error {
            throw firstError
        }
        var succeededIDs = Set<String>()
        var failedIDs = Set<String>()
        for (index, calendar) in calendars.enumerated() {
            if perCalendar[index] != nil {
                succeededIDs.insert(calendar.id)
            } else {
                failedIDs.insert(calendar.id)
            }
        }
        let sortedFailures = failures.sorted(by: { $0.index < $1.index })
        for failure in sortedFailures {
            Log.failure("calendar", "partial calendar refresh skipped \"\(failure.calendar.title)\"", failure.error)
        }
        return CalendarEventsBatch(
            events: perCalendar.compactMap { $0 }.flatMap { $0 }.sorted(by: Self.inOrder),
            succeededCalendarIDs: succeededIDs,
            failedCalendarIDs: failedIDs,
            firstError: sortedFailures.first?.error.localizedDescription
        )
    }

    public func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent {
        let arguments = try Self.createArguments(draft, calendarID: calendar.id, account: account())
        let result = try await run(arguments, failure: "Couldn't add the event")
        guard let created = Self.parseReply(result.stdout, calendar: calendar.id, account: accountEmail) else { throw Self.mayHaveChanged("added") }
        return created
    }

    public func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent {
        let arguments = try Self.updateArguments(event, draft: draft, account: account())
        let result = try await run(arguments, failure: "Couldn't change the event")
        guard let changed = Self.parseReply(result.stdout, calendar: event.calendarID, account: accountEmail) else { throw Self.mayHaveChanged("changed") }
        return changed
    }

    public func retime(_ event: CalendarEvent, start: Date, end: Date) async throws -> CalendarEvent {
        let arguments = try Self.retimeArguments(event, start: start, end: end, account: account())
        let result = try await run(arguments, failure: "Couldn't move the event")
        guard let changed = Self.parseReply(result.stdout, calendar: event.calendarID, account: accountEmail) else { throw Self.mayHaveChanged("moved") }
        return changed
    }

    public func delete(_ event: CalendarEvent) async throws {
        try await delete(event, scope: .single)
    }

    /// All three for an occurrence whose series and own date are known; otherwise only this one, as before.
    public func scopes(for event: CalendarEvent) -> [SeriesScope] {
        guard event.isRecurring, let series = event.seriesID, !series.isEmpty else { return [.single] }
        let dated = event.originalStart?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        return dated ? [.single, .future, .all] : [.single]
    }

    /// A change to this occurrence, this and later ones, or all of them. For all of them with new times, the series' own first
    /// date is read and moved by the same amount, so earlier occurrences are never dropped.
    public func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent {
        guard event.isRecurring, scope != .single else { return try await update(event, to: draft) }
        guard scopes(for: event).contains(scope) else { throw MailError("Google Calendar can't change that many of this event's repeats from here.") }
        let account = try account()
        var times: (start: Date, end: Date)?
        if scope == .all, Self.timesChanged(event, draft) {
            let series = event.seriesID ?? ""
            let result = try await run(Self.eventArguments(calendarID: event.calendarID, eventID: series, account: account), failure: "Couldn't read the repeating event")
            guard let first = Self.parseReply(result.stdout, calendar: event.calendarID, account: accountEmail) else {
                throw MailError("Google Calendar's copy of the repeating event couldn't be read, so nothing was changed.")
            }
            times = Self.seriesTimes(first: first, occurrence: event, draft: draft)
        }
        let arguments = try Self.updateArguments(event, draft: draft, account: account, scope: scope, seriesTimes: times)
        _ = try await run(arguments, failure: "Couldn't change the events")
        // Google answers with the series, not this occurrence: what is drawn is the draft, and a fetch brings the rest.
        var changed = event
        changed.title = GogCalendarBridge.oneLine(draft.title, limit: 200)
        changed.start = draft.start
        changed.end = draft.end
        changed.isAllDay = draft.isAllDay
        changed.location = draft.location.isEmpty ? nil : draft.location
        changed.notes = draft.notes.isEmpty ? nil : draft.notes
        changed.isFree = draft.showAsFree
        return changed
    }

    public func delete(_ event: CalendarEvent, scope: SeriesScope) async throws {
        guard !event.isRecurring || scope == .single || scopes(for: event).contains(scope) else {
            throw MailError("Google Calendar can't delete that many of this event's repeats from here.")
        }
        do {
            _ = try await run(try Self.deleteArguments(event, account: account(), scope: scope), failure: "Couldn't delete the event")
        } catch where Self.isAlreadyGone(error) {
            // Google no longer has it (deleted on another device, or a moment ago): that is what was asked for.
        }
    }

    /// True when Google refused a delete because the event is not there any more: 410 "Resource has been deleted", or 404.
    static func isAlreadyGone(_ error: Error) -> Bool {
        let text = error.localizedDescription.lowercased()
        return text.contains("(410") || text.contains("resource has been deleted") || text.contains("(404") || text.contains("404 not found")
    }

    // MARK: - Reading events

    private func events(in calendar: CalendarInfo, account: String, from: Date, to: Date) async throws -> [CalendarEvent] {
        var found: [CalendarEvent] = []
        var token: String?
        for _ in 0..<Self.pageLimit {
            let arguments = Self.eventsArguments(calendarID: calendar.id, account: account, from: from, to: to, page: token)
            let result = try await readLimiter.withPermit {
                try await self.run(arguments, failure: "Couldn't read the events on \"\(calendar.title)\"")
            }
            guard let object = Self.jsonObject(result.stdout) else { throw MailError("The events on \"\(calendar.title)\" couldn't be read.") }
            if let errorField = object["error"] {
                throw MailError("Couldn't read the events on \"\(calendar.title)\": \(errorField)")
            }
            let list: [[String: Any]]
            if let raw = object["events"] as? [[String: Any]] {
                list = raw
            } else if object["events"] is NSNull {
                list = []
            } else {
                throw MailError("The events on \"\(calendar.title)\" had an unexpected reply.")
            }
            found += list.compactMap { Self.parseEvent($0, calendar: calendar.id, account: self.accountEmail) }
            token = Self.nextToken(object)
            if token == nil { break }
        }
        return found.filter { $0.start < to && ($0.end > from || $0.start >= from) }
    }

    static func inOrder(_ a: CalendarEvent, _ b: CalendarEvent) -> Bool {
        if a.start != b.start { return a.start < b.start }
        let order = a.title.localizedCaseInsensitiveCompare(b.title)
        if order != .orderedSame { return order == .orderedAscending }
        return a.id < b.id
    }

    // MARK: - Arguments

    static func calendarsArguments(account: String, page: String?) -> [String] {
        var arguments = ["calendar", "calendars", "--account=\(account)", "--json", "--max=\(pageSize)"]
        if let page { arguments.append("--page=\(page)") }
        return arguments
    }

    /// Flags first, then `--` so the calendar id can never be read as a flag.
    static func eventsArguments(calendarID: String, account: String, from: Date, to: Date, page: String?) -> [String] {
        var arguments = ["calendar", "events", "--account=\(account)", "--json", "--from=\(GogCalendarBridge.rfc3339(from))", "--to=\(GogCalendarBridge.rfc3339(to))", "--max=\(pageSize)"]
        if let page { arguments.append("--page=\(page)") }
        return arguments + ["--", calendarID]
    }

    /// No attendees, and `--send-updates=none` (gog's choices are all, externalOnly, none; its default is all).
    static func createArguments(_ draft: EventDraft, calendarID: String, account: String) throws -> [String] {
        let fields = try Fields(draft)
        var arguments = ["calendar", "create", calendarID, "--account=\(account)", "--json", "--no-input", "--send-updates=none", "--summary=\(fields.title)"]
        arguments += fields.timeArguments
        if !fields.location.isEmpty { arguments.append("--location=\(fields.location)") }
        if !fields.notes.isEmpty { arguments.append("--description=\(fields.notes)") }
        // gog splits these flags on commas unless they are escaped with a backslash, so the weekday list stays one rule.
        if let rule = draft.repeatRule { arguments.append("--rrule=\(rule.rrule.replacingOccurrences(of: ",", with: "\\,"))") }
        if let reminder = draft.reminder { arguments.append("--reminder=\(reminder.flag)") }
        if draft.withMeet { arguments.append("--with-meet") }
        if draft.showAsFree { arguments.append("--transparency=free") }
        return arguments
    }

    /// Every field is sent, an empty place or notes clearing the old one, so the draft is exactly what the event becomes. gog's update
    /// has no notification flag, and no attendees are ever passed. For one occurrence of a repeating event, `--scope=single` with the
    /// occurrence's original start.
    ///
    /// With `scope` past one occurrence the series is named instead. For all of them the times go only when `seriesTimes` gives
    /// them (the series' own first date, moved); otherwise they are left out, so the series keeps where it starts.
    static func updateArguments(_ event: CalendarEvent, draft: EventDraft, account: String, scope: SeriesScope = .single,
                                seriesTimes: (start: Date, end: Date)? = nil) throws -> [String] {
        let fields = try Fields(draft)
        var arguments = ["calendar", "update", "--account=\(account)", "--json", "--no-input", "--summary=\(fields.title)"]
        if scope == .all && event.isRecurring {
            if let seriesTimes {
                guard seriesTimes.end > seriesTimes.start else { throw MailError("The event has to end after it starts.") }
                arguments += timeArguments(start: seriesTimes.start, end: seriesTimes.end, isAllDay: draft.isAllDay)
            }
        } else {
            arguments += fields.timeArguments
        }
        arguments += ["--location=\(fields.location)", "--description=\(fields.notes)"]
        // Never a repeat rule or a Meet link. An alert only when one is picked, and busy or free only when it differs from the event.
        if let reminder = draft.reminder { arguments.append("--reminder=\(reminder.flag)") }
        if draft.showAsFree != event.isFree { arguments.append(draft.showAsFree ? "--transparency=free" : "--transparency=busy") }
        let scoped = try scopeArguments(event, scope: scope, doing: "changed")
        return arguments + scoped.flags + ["--", event.calendarID, scoped.target]
    }

    /// Reads one event (here, a repeating event's series) by id.
    static func eventArguments(calendarID: String, eventID: String, account: String) -> [String] {
        ["calendar", "event", "--account=\(account)", "--json", "--", calendarID, eventID]
    }

    /// True when the draft moves or resizes the occurrence, or turns all day on or off.
    static func timesChanged(_ event: CalendarEvent, _ draft: EventDraft) -> Bool {
        draft.start != event.start || draft.end != event.end || draft.isAllDay != event.isAllDay
    }

    /// The series' new times when one occurrence was moved and the change goes to all of them: the series' first day moved by as
    /// many days as the occurrence was, at the occurrence's new time of day and length. All day keeps whole days.
    static func seriesTimes(first: CalendarEvent, occurrence: CalendarEvent, draft: EventDraft) -> (start: Date, end: Date) {
        let calendar = LocalTime.calendar
        let shift = calendar.dateComponents([.day], from: calendar.startOfDay(for: occurrence.start), to: calendar.startOfDay(for: draft.start)).day ?? 0
        let firstDay = calendar.date(byAdding: .day, value: shift, to: calendar.startOfDay(for: first.start)) ?? first.start
        if draft.isAllDay {
            let days = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: draft.start), to: calendar.startOfDay(for: draft.end)).day ?? 1)
            return (firstDay, calendar.date(byAdding: .day, value: days, to: firstDay) ?? firstDay)
        }
        let clock = calendar.dateComponents([.hour, .minute], from: draft.start)
        let start = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: firstDay) ?? firstDay
        return (start, start.addingTimeInterval(draft.end.timeIntervalSince(draft.start)))
    }

    /// Only the times, and the scope for one occurrence of a repeating event. gog changes just the fields it is given, so the
    /// title, place and notes stay exactly as Google holds them.
    static func retimeArguments(_ event: CalendarEvent, start: Date, end: Date, account: String) throws -> [String] {
        guard end > start else { throw MailError("The event has to end after it starts.") }
        var arguments = ["calendar", "update", "--account=\(account)", "--json", "--no-input"]
        arguments += timeArguments(start: start, end: end, isAllDay: event.isAllDay)
        let scoped = try scopeArguments(event, scope: .single, doing: "moved")
        return arguments + scoped.flags + ["--", event.calendarID, scoped.target]
    }

    /// `--force` skips the confirmation and `--no-input` makes gog fail instead of waiting on a prompt.
    static func deleteArguments(_ event: CalendarEvent, account: String, scope: SeriesScope = .single) throws -> [String] {
        let scoped = try scopeArguments(event, scope: scope, doing: "deleted")
        return ["calendar", "delete", "--account=\(account)", "--force", "--no-input", "--json"] + scoped.flags + ["--", event.calendarID, scoped.target]
    }

    /// The scope flags and the event id to name. gog's own default scope is all, so an occurrence of a repeating event always
    /// says its scope. Only this one names the occurrence itself, as it always has; this and following, and all of them, name
    /// the series (gog cuts the series at the original start for this and following).
    static func scopeArguments(_ event: CalendarEvent, scope: SeriesScope, doing verb: String) throws -> (flags: [String], target: String) {
        guard event.isRecurring else { return ([], event.eventID) }
        let series = event.seriesID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let original = event.originalStart?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        switch scope {
        case .all:
            guard let series else { throw MailError("This repeating event's series isn't known, so nothing was \(verb). Try again after a refresh.") }
            return (["--scope=all"], series)
        case .single, .future:
            guard let original else {
                throw MailError("This repeating event's own date isn't known, so it wasn't \(verb). Changing it could affect every repeat.")
            }
            if scope == .future && series == nil {
                throw MailError("This repeating event's series isn't known, so nothing was \(verb). Try again after a refresh.")
            }
            return (["--scope=\(scope.rawValue)", "--original-start=\(original)"], scope == .future ? (series ?? event.eventID) : event.eventID)
        }
    }

    /// A draft checked and cleaned, with its time flags worked out.
    private struct Fields {
        let title: String, location: String, notes: String
        let timeArguments: [String]

        init(_ draft: EventDraft) throws {
            title = GogCalendarBridge.oneLine(draft.title, limit: 200)
            guard !title.isEmpty else { throw MailError("The event needs a title.") }
            guard draft.end > draft.start else { throw MailError("The event has to end after it starts.") }
            location = GogCalendarBridge.oneLine(draft.location, limit: 300)
            notes = String(draft.notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
            timeArguments = GogCalendarSource.timeArguments(start: draft.start, end: draft.end, isAllDay: draft.isAllDay)
        }
    }

    static func timeArguments(start: Date, end: Date, isAllDay: Bool) -> [String] {
        guard isAllDay else { return ["--from=\(GogCalendarBridge.rfc3339(start))", "--to=\(GogCalendarBridge.rfc3339(end))"] }
        // gog says only "use date-only in --from/--to". Google's own all-day end is the day after the last day.
        let first = LocalTime.dayString(start)
        var last = LocalTime.dayString(end)
        if last <= first, let day = GogCalendarBridge.Day(first) { last = day.next().text }
        return ["--all-day", "--from=\(first)", "--to=\(last)"]
    }

    // MARK: - Reading replies

    static func jsonObject(_ text: String) -> [String: Any]? {
        guard let data = text.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func nextToken(_ object: [String: Any]) -> String? {
        let token = (object["nextPageToken"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return token?.isEmpty == false ? token : nil
    }

    static func parseCalendar(_ object: [String: Any], account: String) -> CalendarInfo? {
        guard let id = (object["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        func text(_ key: String) -> String? {
            let value = (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        let color = text("backgroundColor").flatMap { isHexColor($0) ? $0 : nil } ?? "#888888"
        let role = text("accessRole")
        return CalendarInfo(
            id: id, accountEmail: account, title: text("summaryOverride") ?? text("summary") ?? id, colorHex: color,
            canEdit: role == "owner" || role == "writer",
            isPrimary: jsonBool(object["primary"]) == true || id.caseInsensitiveCompare(account) == .orderedSame,
            isSelected: jsonBool(object["selected"]) ?? false)
    }

    private static func isHexColor(_ text: String) -> Bool {
        text.count == 7 && text.first == "#" && text.dropFirst().allSatisfy { $0.isHexDigit && $0.isASCII }
    }

    /// The event under `{"event":…}` or at the top level.
    static func parseReply(_ stdout: String, calendar: String, account: String) -> CalendarEvent? {
        guard let top = jsonObject(stdout) else { return nil }
        for object in [top["event"] as? [String: Any], top].compactMap({ $0 }) {
            if let event = parseEvent(object, calendar: calendar, account: account) { return event }
        }
        return nil
    }

    /// Nil for an event without an id or a usable start and end. Cancelled events are parsed here and left out by the caller's filter.
    static func parseEvent(_ object: [String: Any], calendar: String, account: String) -> CalendarEvent? {
        guard (object["status"] as? String)?.lowercased() != "cancelled" else { return nil }
        guard let eventID = (object["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !eventID.isEmpty,
              let startObject = object["start"] as? [String: Any], let endObject = object["end"] as? [String: Any],
              let start = moment(startObject), let end = moment(endObject), start.allDay == end.allDay, end.date >= start.date else { return nil }
        var endDate = end.date
        if start.allDay && endDate == start.date, let next = LocalTime.calendar.date(byAdding: .day, value: 1, to: start.date) { endDate = next }

        let title = (object["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let place = (object["location"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = (object["description"] as? String).map(plainText)
        let link = (object["htmlLink"] as? String).flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        let original = (object["originalStartTime"] as? [String: Any]).flatMap { ($0["dateTime"] as? String) ?? ($0["date"] as? String) }
        let guests = (object["attendees"] as? [[String: Any]]) ?? []
        let me = guests.first { jsonBool($0["self"]) == true }
        let recurring = ((object["recurringEventId"] as? String)?.isEmpty == false)

        var event = CalendarEvent(
            id: "\(calendar)/\(eventID)", eventID: eventID, calendarID: calendar, accountEmail: account,
            title: title.isEmpty ? "(No title)" : title, start: start.date, end: endDate, isAllDay: start.allDay,
            location: place?.isEmpty == false ? place : nil, notes: notes?.isEmpty == false ? notes : nil, webURL: link,
            isRecurring: recurring, originalStart: recurring ? original : nil,
            isFree: (object["transparency"] as? String) == "transparent",
            guestCount: guests.filter { jsonBool($0["self"]) != true }.count,
            myResponse: me?["responseStatus"] as? String,
            meetingURL: meetingURL(object, place: place, notes: notes), alertMinutes: alertMinutes(object),
            seriesID: recurring ? (object["recurringEventId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
        event.iCalUID = (object["iCalUID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return event
    }

    /// The event's own popup alert nearest its start, in minutes before. Nil when it uses the calendar's default or sets none.
    static func alertMinutes(_ object: [String: Any]) -> Int? {
        guard let reminders = object["reminders"] as? [String: Any], jsonBool(reminders["useDefault"]) != true else { return nil }
        let popups = ((reminders["overrides"] as? [[String: Any]]) ?? []).filter { ($0["method"] as? String) == "popup" }
        return popups.compactMap { jsonInt($0["minutes"]) }.filter { $0 >= 0 }.min()
    }

    static func jsonBool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        #if canImport(CoreFoundation) && !os(Windows)
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue }
        if type(of: value) == Bool.self, let b = value as? Bool { return b }
        return nil
        #else
        if type(of: value) == Bool.self, let b = value as? Bool { return b }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode == "B" || typeCode == "c" { return number.boolValue }
        }
        return nil
        #endif
    }

    private static func jsonInt(_ value: Any?) -> Int? {
        guard let value else { return nil }
        #if canImport(CoreFoundation) && !os(Windows)
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue }
        return nil
        #else
        if type(of: value) == Bool.self { return nil }
        if type(of: value) == Int.self, let i = value as? Int { return i }
        if type(of: value) == Double.self, let d = value as? Double, d.isFinite { return Int(d) }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode != "B" && typeCode != "c" { return number.intValue }
        }
        return nil
        #endif
    }

    private static let meetingURLRegex = try! NSRegularExpression(
        pattern: #"https://(?:[a-z0-9-]+\.)?(?:meet\.google\.com/[a-z0-9-]+|zoom\.us/j/[0-9]+(?:\?[^\s<>"]*)?|teams\.microsoft\.com/l/meetup-join/[^\s<>"]+)"#,
        options: [.caseInsensitive]
    )
    private static let lineBreakTagRegex = try! NSRegularExpression(
        pattern: #"<(?:br\s*/?|/(?:p|div|li|h[1-6]|tr)\s*)>"#,
        options: [.caseInsensitive]
    )
    private static let listItemTagRegex = try! NSRegularExpression(
        pattern: #"<li[^>]*>"#,
        options: [.caseInsensitive]
    )
    private static let htmlTagRegex = try! NSRegularExpression(pattern: #"<[^>]*>"#)
    private static let excessiveNewlinesRegex = try! NSRegularExpression(pattern: #"\n{3,}"#)
    private static let numericEntityRegex = try! NSRegularExpression(pattern: #"&#(x[0-9a-fA-F]+|[0-9]+);"#)

    private final class InstantParser: @unchecked Sendable {
        private let lock = NSLock()
        private let plain: ISO8601DateFormatter
        private let fractional: ISO8601DateFormatter

        init() {
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            self.plain = plain
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.fractional = fractional
        }

        func parse(_ text: String) -> Date? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return lock.withLock {
                if trimmed.contains(".") {
                    return fractional.date(from: trimmed) ?? plain.date(from: trimmed)
                }
                return plain.date(from: trimmed) ?? fractional.date(from: trimmed)
            }
        }
    }

    private static let instantParser = InstantParser()

    private static func replacing(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// The call to join: Google's own Meet link, else a video entry in its conference data, else a Meet, Zoom or Teams link
    /// written in the place or the notes. Only https links count.
    static func meetingURL(_ object: [String: Any], place: String?, notes: String?) -> URL? {
        func secure(_ text: String?) -> URL? {
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), let url = URL(string: text), url.scheme?.lowercased() == "https",
                  url.host != nil else { return nil }
            return url
        }
        if let link = secure(object["hangoutLink"] as? String) { return link }
        let points = ((object["conferenceData"] as? [String: Any])?["entryPoints"] as? [[String: Any]]) ?? []
        if let video = points.first(where: { ($0["entryPointType"] as? String) == "video" }), let link = secure(video["uri"] as? String) { return link }
        for text in [place, notes].compactMap({ $0 }) {
            guard text.contains("://") else { continue }
            let nsRange = NSRange(text.startIndex..., in: text)
            if let match = Self.meetingURLRegex.firstMatch(in: text, range: nsRange),
               let range = Range(match.range, in: text),
               let link = secure(String(text[range])) {
                return link
            }
        }
        return nil
    }

    /// A `{"dateTime":…}` or `{"date":…}` value as an instant, and whether it is an all-day date.
    private static func moment(_ object: [String: Any]) -> (date: Date, allDay: Bool)? {
        if let text = object["dateTime"] as? String {
            return parseInstant(text).map { ($0, false) }
        }
        if let text = object["date"] as? String, let day = GogCalendarBridge.Day(text), let date = LocalTime.date(fromDay: day.text) {
            return (date, true)
        }
        return nil
    }

    /// RFC 3339 with an offset or `Z`, with or without fractional seconds.
    static func parseInstant(_ text: String) -> Date? {
        Self.instantParser.parse(text)
    }

    /// Google's description as plain text: line-breaking tags become newlines, other tags go, common entities are decoded, 4000 characters at most.
    static func plainText(_ html: String) -> String {
        var text = html
        if text.contains("<") {
            text = replacing(Self.lineBreakTagRegex, in: text, with: "\n")
            text = replacing(Self.listItemTagRegex, in: text, with: "- ")
            text = replacing(Self.htmlTagRegex, in: text, with: "")
        }
        text = decodeEntities(text)
        if text.contains("\n\n\n") {
            text = replacing(Self.excessiveNewlinesRegex, in: text, with: "\n\n")
        }
        return String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        let named = ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (entity, value) in named { result = result.replacingOccurrences(of: entity, with: value) }
        // Numeric entities such as &#8217; or &#x2019;.
        if result.contains("&#") {
            let whole = NSRange(result.startIndex..., in: result)
            for match in Self.numericEntityRegex.matches(in: result, range: whole).reversed() {
                guard let range = Range(match.range, in: result), let body = Range(match.range(at: 1), in: result) else { continue }
                let digits = result[body]
                let code = digits.hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                if let code, let scalar = Unicode.Scalar(code) { result.replaceSubrange(range, with: String(Character(scalar))) }
            }
        }
        // &amp; last, so "&amp;lt;" ends up as the text "&lt;" and not "<".
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: - Running

    func account() throws -> String {
        let trimmed = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MailError("There's no Google account set up for the calendar.") }
        return trimmed
    }

    private static func mayHaveChanged(_ verb: String) -> MailError {
        MailError("Google Calendar didn't say whether the event was \(verb). It may have been, so check your calendar before trying again.")
    }

    func run(_ arguments: [String], failure: String) async throws -> ShellResult {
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
            let last = GogCalendarBridge.lastLine(result.stderr) ?? GogCalendarBridge.lastLine(result.stdout)
            throw MailError(last.map { "\(failure): \($0)" } ?? "\(failure). gog gave no reason.")
        }
        return result
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Platform-aware `gog` executable lookup shared by Calendar sources and bridge.
/// On Windows, strictly resolves `.exe` binaries and refuses `.bat`/`.cmd`/`.ps1` wrappers and WindowsApps Store stubs.
@usableFromInline
enum GogCalendarLocator {
    @usableFromInline
    static func findGog() -> String? {
        findGog(
            environment: ProcessInfo.processInfo.environment,
            executableDirectory: Bundle.main.executableURL?.deletingLastPathComponent().nativeFilePath
        )
    }

    static func findGog(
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

    static func isSafeWindowsExecutable(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let normalized = trimmed.replacingOccurrences(of: "/", with: "\\").lowercased()
        guard normalized.hasSuffix(".exe") else { return false }
        if normalized.contains("\\microsoft\\windowsapps\\") { return false }
        return true
    }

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
            add(override.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"")))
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
}

/// Cancellation-aware async concurrency limiter that bounds in-flight calendar subprocesses without blocking Swift Concurrency threads.
final class CalendarConcurrencyLimiter: @unchecked Sendable {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var available: Int
    private var waiters: [Waiter] = []

    init(limit: Int) {
        self.available = max(1, limit)
    }

    func withPermit<T>(_ operation: () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                var immediate: Result<Void, Error>?
                lock.withLock {
                    if Task.isCancelled {
                        immediate = .failure(CancellationError())
                    } else if available > 0 {
                        available -= 1
                        immediate = .success(())
                    } else {
                        waiters.append(Waiter(id: waiterID, continuation: continuation))
                    }
                }
                if let immediate {
                    continuation.resume(with: immediate)
                }
            }
        } onCancel: {
            let cancelled: CheckedContinuation<Void, Error>? = lock.withLock {
                if let index = waiters.firstIndex(where: { $0.id == waiterID }) {
                    return waiters.remove(at: index).continuation
                }
                return nil
            }
            cancelled?.resume(throwing: CancellationError())
        }
    }

    private func release() {
        let next: CheckedContinuation<Void, Error>? = lock.withLock {
            if !waiters.isEmpty {
                return waiters.removeFirst().continuation
            }
            available += 1
            return nil
        }
        next?.resume(returning: ())
    }
}
