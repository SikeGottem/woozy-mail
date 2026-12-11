// Direct Google Calendar REST API v3 source and bridge backed by native GoogleAuth OAuth tokens: zero gog CLI dependency.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import WoozyMailCore
import WoozyMailGmail

/// Direct Google Calendar v3 source for one Google account signed in with native OAuth.
public struct GoogleCalendarSource: CalendarSource {
    public static let apiBase = "https://www.googleapis.com/calendar/v3"
    static let pageLimit = 20
    static let pageSize = 250

    public let accountEmail: String
    private let auth: GoogleAuth
    private let http: GoogleHTTPSending

    public init(accountEmail: String, auth: GoogleAuth, http: GoogleHTTPSending = GoogleURLSessionHTTP()) {
        self.accountEmail = accountEmail
        self.auth = auth
        self.http = http
    }

    // MARK: - CalendarSource

    public func calendars() async throws -> [CalendarInfo] {
        var found: [CalendarInfo] = []
        var pageToken: String?
        for _ in 0..<Self.pageLimit {
            var query: [(String, String)] = [("maxResults", String(Self.pageSize))]
            if let pageToken { query.append(("pageToken", pageToken)) }
            let url = GoogleURLBuilder.url("\(Self.apiBase)/users/me/calendarList", query)
            let response = try await authorizedRequest(method: "GET", url: url, failure: "Couldn't read your list of calendars")
            guard let object = jsonObject(response.body) else {
                throw MailError("Google Calendar's list of calendars couldn't be read.")
            }
            let items = object["items"] as? [[String: Any]] ?? []
            found += items.compactMap { GogCalendarSource.parseCalendar($0, account: accountEmail) }
            pageToken = GogCalendarSource.nextToken(object)
            if pageToken == nil { break }
        }
        return found
    }

    public func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        try await fetchEvents(in: calendars, from: from, to: to).events
    }

    private struct FetchResult: Sendable {
        let index: Int
        let calendar: CalendarInfo
        let events: [CalendarEvent]?
        let error: (any Error)?
    }

    public func fetchEvents(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> CalendarEventsBatch {
        guard !calendars.isEmpty else { return CalendarEventsBatch(events: [], succeededCalendarIDs: []) }
        var perCalendar: [[CalendarEvent]?] = Array(repeating: nil, count: calendars.count)
        var failures: [(index: Int, calendar: CalendarInfo, error: Error)] = []

        await withTaskGroup(of: FetchResult.self) { group in
            for index in calendars.indices {
                let calendar = calendars[index]
                group.addTask { [index, calendar] in
                    do {
                        let found = try await self.listEvents(in: calendar, from: from, to: to)
                        return FetchResult(index: index, calendar: calendar, events: found, error: nil)
                    } catch {
                        return FetchResult(index: index, calendar: calendar, events: nil, error: error)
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

        if perCalendar.allSatisfy({ $0 == nil }), let firstError = failures.min(by: { $0.index < $1.index })?.error {
            throw firstError
        }

        var succeededIDs = Set<String>()
        var failedIDs = Set<String>()
        for (index, calendar) in calendars.enumerated() {
            if perCalendar[index] != nil { succeededIDs.insert(calendar.id) } else { failedIDs.insert(calendar.id) }
        }
        let sortedFailures = failures.sorted { $0.index < $1.index }
        for failure in sortedFailures {
            Log.failure("calendar", "partial calendar refresh skipped \"\(failure.calendar.title)\"", failure.error)
        }
        return CalendarEventsBatch(
            events: perCalendar.compactMap { $0 }.flatMap { $0 }.sorted(by: GogCalendarSource.inOrder),
            succeededCalendarIDs: succeededIDs,
            failedCalendarIDs: failedIDs,
            firstError: sortedFailures.first?.error.localizedDescription
        )
    }

    public func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent {
        let title = GogCalendarBridge.oneLine(draft.title, limit: 200)
        guard !title.isEmpty else { throw MailError("The event needs a title.") }
        guard draft.end > draft.start else { throw MailError("The event has to end after it starts.") }

        var payload: [String: Any] = [
            "summary": title,
            "start": Self.momentPayload(draft.start, isAllDay: draft.isAllDay),
            "end": Self.endMomentPayload(start: draft.start, end: draft.end, isAllDay: draft.isAllDay),
        ]
        let place = GogCalendarBridge.oneLine(draft.location, limit: 300)
        if !place.isEmpty { payload["location"] = place }
        let notes = String(draft.notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        if !notes.isEmpty { payload["description"] = notes }
        if let rule = draft.repeatRule { payload["recurrence"] = [rule.rrule] }
        if let reminder = draft.reminder { payload["reminders"] = Self.reminderPayload(reminder) }
        if draft.showAsFree { payload["transparency"] = "transparent" }
        if draft.withMeet {
            payload["conferenceData"] = [
                "createRequest": [
                    "requestId": UUID().uuidString,
                    "conferenceSolutionKey": ["type": "hangoutsMeet"],
                ],
            ]
        }

        var query: [(String, String)] = [("sendUpdates", "none")]
        if draft.withMeet { query.append(("conferenceDataVersion", "1")) }
        let calID = GoogleURLBuilder.encode(calendar.id)
        let url = GoogleURLBuilder.url("\(Self.apiBase)/calendars/\(calID)/events", query)
        let body = try JSONSerialization.data(withJSONObject: payload)
        let response = try await authorizedRequest(
            method: "POST",
            url: url,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: body,
            failure: "Couldn't add the event"
        )
        guard let object = jsonObject(response.body),
              let created = GogCalendarSource.parseEvent(object, calendar: calendar.id, account: accountEmail) else {
            throw MailError("Google Calendar didn't say whether the event was added. It may have been, so check your calendar before trying again.")
        }
        return created
    }

    public func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent {
        try await update(event, to: draft, scope: .single)
    }

    public func scopes(for event: CalendarEvent) -> [SeriesScope] {
        guard event.isRecurring, let series = event.seriesID, !series.isEmpty else { return [.single] }
        return [.single, .all]
    }

    public func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent {
        let title = GogCalendarBridge.oneLine(draft.title, limit: 200)
        guard !title.isEmpty else { throw MailError("The event needs a title.") }
        guard draft.end > draft.start else { throw MailError("The event has to end after it starts.") }

        let targetEventID: String
        var payload: [String: Any] = [
            "summary": title,
            "location": GogCalendarBridge.oneLine(draft.location, limit: 300),
            "description": String(draft.notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000)),
        ]
        if let reminder = draft.reminder { payload["reminders"] = Self.reminderPayload(reminder) }
        if draft.showAsFree != event.isFree { payload["transparency"] = draft.showAsFree ? "transparent" : "opaque" }

        if event.isRecurring && scope == .all {
            guard let series = event.seriesID, !series.isEmpty else {
                throw MailError("This repeating event's series isn't known, so nothing was changed. Try again after a refresh.")
            }
            targetEventID = series
            if GogCalendarSource.timesChanged(event, draft) {
                let first = try await fetchEvent(calendarID: event.calendarID, eventID: series)
                let moved = GogCalendarSource.seriesTimes(first: first, occurrence: event, draft: draft)
                payload["start"] = Self.momentPayload(moved.start, isAllDay: draft.isAllDay)
                payload["end"] = Self.endMomentPayload(start: moved.start, end: moved.end, isAllDay: draft.isAllDay)
            }
        } else {
            targetEventID = event.eventID
            payload["start"] = Self.momentPayload(draft.start, isAllDay: draft.isAllDay)
            payload["end"] = Self.endMomentPayload(start: draft.start, end: draft.end, isAllDay: draft.isAllDay)
        }

        let calID = GoogleURLBuilder.encode(event.calendarID)
        let evID = GoogleURLBuilder.encode(targetEventID)
        let url = GoogleURLBuilder.url("\(Self.apiBase)/calendars/\(calID)/events/\(evID)", [("sendUpdates", "none")])
        let body = try JSONSerialization.data(withJSONObject: payload)
        let response = try await authorizedRequest(
            method: "PATCH",
            url: url,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: body,
            failure: "Couldn't change the event"
        )
        if event.isRecurring && scope == .all {
            var changed = event
            changed.title = title
            changed.start = draft.start
            changed.end = draft.end
            changed.isAllDay = draft.isAllDay
            changed.location = draft.location.isEmpty ? nil : draft.location
            changed.notes = draft.notes.isEmpty ? nil : draft.notes
            changed.isFree = draft.showAsFree
            return changed
        }
        guard let object = jsonObject(response.body),
              let updated = GogCalendarSource.parseEvent(object, calendar: event.calendarID, account: accountEmail) else {
            throw MailError("Google Calendar didn't say whether the event was changed. It may have been, so check your calendar before trying again.")
        }
        return updated
    }

    public func retime(_ event: CalendarEvent, start: Date, end: Date) async throws -> CalendarEvent {
        guard end > start else { throw MailError("The event has to end after it starts.") }
        let payload: [String: Any] = [
            "start": Self.momentPayload(start, isAllDay: event.isAllDay),
            "end": Self.endMomentPayload(start: start, end: end, isAllDay: event.isAllDay),
        ]
        let calID = GoogleURLBuilder.encode(event.calendarID)
        let evID = GoogleURLBuilder.encode(event.eventID)
        let url = GoogleURLBuilder.url("\(Self.apiBase)/calendars/\(calID)/events/\(evID)", [("sendUpdates", "none")])
        let body = try JSONSerialization.data(withJSONObject: payload)
        let response = try await authorizedRequest(
            method: "PATCH",
            url: url,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: body,
            failure: "Couldn't move the event"
        )
        guard let object = jsonObject(response.body),
              let updated = GogCalendarSource.parseEvent(object, calendar: event.calendarID, account: accountEmail) else {
            throw MailError("Google Calendar didn't say whether the event was moved. It may have been, so check your calendar before trying again.")
        }
        return updated
    }

    public func delete(_ event: CalendarEvent) async throws {
        try await delete(event, scope: .single)
    }

    public func delete(_ event: CalendarEvent, scope: SeriesScope) async throws {
        let targetID: String
        if event.isRecurring && scope == .all {
            guard let series = event.seriesID, !series.isEmpty else {
                throw MailError("This repeating event's series isn't known, so nothing was deleted. Try again after a refresh.")
            }
            targetID = series
        } else {
            targetID = event.eventID
        }
        let calID = GoogleURLBuilder.encode(event.calendarID)
        let evID = GoogleURLBuilder.encode(targetID)
        let url = GoogleURLBuilder.url("\(Self.apiBase)/calendars/\(calID)/events/\(evID)", [("sendUpdates", "none")])
        do {
            _ = try await authorizedRequest(method: "DELETE", url: url, failure: "Couldn't delete the event", allowAlreadyGone: true)
        } catch where GogCalendarSource.isAlreadyGone(error) {
            // Already deleted elsewhere.
        }
    }

    public func respond(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool) async throws {
        let series = event.recurringEventID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetID = (wholeSeries && series?.isEmpty == false) ? series! : event.eventID
        guard !targetID.isEmpty, !event.calendarID.isEmpty else {
            throw MailError("This event's id isn't known, so it can't be answered here.")
        }

        // Read current attendees so we preserve everyone else and only update our own responseStatus.
        let calID = GoogleURLBuilder.encode(event.calendarID)
        let evID = GoogleURLBuilder.encode(targetID)
        let getURL = URL(string: "\(Self.apiBase)/calendars/\(calID)/events/\(evID)")!
        let existingResp = try await authorizedRequest(method: "GET", url: getURL, failure: "Couldn't read the invitation")
        guard let existing = jsonObject(existingResp.body) else {
            throw MailError("Google Calendar returned something unreadable for this invitation.")
        }
        var attendees = (existing["attendees"] as? [[String: Any]]) ?? []
        var updatedSelf = false
        for idx in attendees.indices {
            let isSelf = GogCalendarSource.jsonBool(attendees[idx]["self"]) == true
            let emailMatch = (attendees[idx]["email"] as? String)?.caseInsensitiveCompare(accountEmail) == .orderedSame
            if isSelf || emailMatch {
                attendees[idx]["responseStatus"] = answer.rawValue
                updatedSelf = true
            }
        }
        if !updatedSelf {
            attendees.append(["email": accountEmail, "self": true, "responseStatus": answer.rawValue])
        }
        let patchBody = try JSONSerialization.data(withJSONObject: ["attendees": attendees])
        _ = try await authorizedRequest(
            method: "PATCH",
            url: getURL,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: patchBody,
            failure: "Couldn't send your answer"
        )
    }

    // MARK: - Internal helpers

    private func listEvents(in calendar: CalendarInfo, from: Date, to: Date) async throws -> [CalendarEvent] {
        var found: [CalendarEvent] = []
        var pageToken: String?
        let calID = GoogleURLBuilder.encode(calendar.id)
        for _ in 0..<Self.pageLimit {
            var query: [(String, String)] = [
                ("singleEvents", "true"),
                ("orderBy", "startTime"),
                ("timeMin", GogCalendarBridge.rfc3339(from)),
                ("timeMax", GogCalendarBridge.rfc3339(to)),
                ("maxResults", String(Self.pageSize)),
            ]
            if let pageToken { query.append(("pageToken", pageToken)) }
            let url = GoogleURLBuilder.url("\(Self.apiBase)/calendars/\(calID)/events", query)
            let response = try await authorizedRequest(method: "GET", url: url, failure: "Couldn't read the events on \"\(calendar.title)\"")
            guard let object = jsonObject(response.body) else {
                throw MailError("The events on \"\(calendar.title)\" couldn't be read.")
            }
            let items = object["items"] as? [[String: Any]] ?? []
            found += items.compactMap { GogCalendarSource.parseEvent($0, calendar: calendar.id, account: accountEmail) }
            pageToken = GogCalendarSource.nextToken(object)
            if pageToken == nil { break }
        }
        return found.filter { $0.start < to && ($0.end > from || $0.start >= from) }
    }

    private func fetchEvent(calendarID: String, eventID: String) async throws -> CalendarEvent {
        let calID = GoogleURLBuilder.encode(calendarID)
        let evID = GoogleURLBuilder.encode(eventID)
        let url = URL(string: "\(Self.apiBase)/calendars/\(calID)/events/\(evID)")!
        let response = try await authorizedRequest(method: "GET", url: url, failure: "Couldn't read the repeating event")
        guard let object = jsonObject(response.body),
              let event = GogCalendarSource.parseEvent(object, calendar: calendarID, account: accountEmail) else {
            throw MailError("Google Calendar's copy of the repeating event couldn't be read, so nothing was changed.")
        }
        return event
    }

    private func authorizedRequest(
        method: String,
        url: URL,
        headers: [String: String] = ["Accept": "application/json"],
        body: Data? = nil,
        failure: String,
        allowAlreadyGone: Bool = false
    ) async throws -> GoogleHTTPResponse {
        var token = try await auth.accessToken(for: accountEmail)
        var reqHeaders = headers
        reqHeaders["Authorization"] = "Bearer \(token)"
        var response = try await http.send(GoogleHTTPRequest(method: method, url: url, headers: reqHeaders, body: body))
        if response.status == 401 {
            token = try await auth.accessToken(for: accountEmail, failedToken: token)
            reqHeaders["Authorization"] = "Bearer \(token)"
            response = try await http.send(GoogleHTTPRequest(method: method, url: url, headers: reqHeaders, body: body))
        }
        if response.isSuccess { return response }
        if allowAlreadyGone && (response.status == 404 || response.status == 410) { return response }
        let msg = extractErrorMessage(response.body)
        throw MailError(msg.map { "\(failure): \($0)" } ?? "\(failure) (HTTP \(response.status)).")
    }

    private func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func extractErrorMessage(_ data: Data) -> String? {
        guard let obj = jsonObject(data),
              let err = obj["error"] as? [String: Any],
              let msg = err["message"] as? String, !msg.isEmpty else { return nil }
        return String(msg.prefix(200))
    }

    static func momentPayload(_ date: Date, isAllDay: Bool) -> [String: String] {
        if isAllDay { return ["date": LocalTime.dayString(date)] }
        return ["dateTime": GogCalendarBridge.rfc3339(date)]
    }

    static func endMomentPayload(start: Date, end: Date, isAllDay: Bool) -> [String: String] {
        guard isAllDay else { return ["dateTime": GogCalendarBridge.rfc3339(end)] }
        let first = LocalTime.dayString(start)
        var last = LocalTime.dayString(end)
        if last <= first, let day = GogCalendarBridge.Day(first) { last = day.next().text }
        return ["date": last]
    }

    static func reminderPayload(_ reminder: Reminder) -> [String: Any] {
        let minutes: Int
        switch reminder {
        case .tenMinutes: minutes = 10
        case .thirtyMinutes: minutes = 30
        case .hour: minutes = 60
        case .day: minutes = 24 * 60
        }
        return [
            "useDefault": false,
            "overrides": [["method": "popup", "minutes": minutes]],
        ]
    }
}

/// Direct Google Calendar v3 bridge for email-detected "Add to calendar" and Undo.
/// Never passes attendees and always sends `sendUpdates=none`.
public struct GoogleCalendarBridge: CalendarBridge {
    public static let calendarID = "primary"

    private let auth: GoogleAuth
    private let http: GoogleHTTPSending

    public init(auth: GoogleAuth, http: GoogleHTTPSending = GoogleURLSessionHTTP()) {
        self.auth = auth
        self.http = http
    }

    public func addEvent(_ new: NewEvent) async throws -> CreatedEvent {
        let event = new.event
        let account = new.accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty else { throw MailError("There's no Google account to add the event to.") }
        let title = GogCalendarBridge.oneLine(event.title, limit: 200)
        guard !title.isEmpty else { throw MailError("The event has no title, so it wasn't added.") }
        guard let day = GogCalendarBridge.Day(event.date) else {
            throw MailError("The event's date (\(GogCalendarBridge.oneLine(event.date, limit: 30))) isn't a real date, so it wasn't added.")
        }

        var payload: [String: Any] = ["summary": title]
        if let startText = event.time {
            guard let start = GogCalendarBridge.Clock(startText) else {
                throw MailError("The event's start time (\(GogCalendarBridge.oneLine(startText, limit: 20))) isn't a real time, so it wasn't added.")
            }
            guard let startDate = day.date(at: start) else {
                throw MailError("\(day.text) \(startText) isn't a time that exists here, so the event wasn't added.")
            }
            var endDate = startDate.addingTimeInterval(3600)
            if let endText = event.endTime?.trimmingCharacters(in: .whitespaces), !endText.isEmpty {
                guard let end = GogCalendarBridge.Clock(endText) else {
                    throw MailError("The event's end time (\(GogCalendarBridge.oneLine(endText, limit: 20))) isn't a real time, so it wasn't added.")
                }
                if let sameDay = day.date(at: end), sameDay > startDate { endDate = sameDay }
            }
            payload["start"] = ["dateTime": GogCalendarBridge.rfc3339(startDate)]
            payload["end"] = ["dateTime": GogCalendarBridge.rfc3339(endDate)]
        } else {
            payload["start"] = ["date": day.text]
            payload["end"] = ["date": day.next().text]
        }
        if let place = event.place.map({ GogCalendarBridge.oneLine($0, limit: 300) }), !place.isEmpty {
            payload["location"] = place
        }
        let notes = String(new.notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        if !notes.isEmpty { payload["description"] = notes }

        let url = GoogleURLBuilder.url("\(GoogleCalendarSource.apiBase)/calendars/\(Self.calendarID)/events", [("sendUpdates", "none")])
        let body = try JSONSerialization.data(withJSONObject: payload)
        let response = try await send(method: "POST", url: url, account: account, body: body, failure: "Couldn't add the event to your calendar")
        let stdout = String(decoding: response.body, as: UTF8.self)
        guard let found = GogCalendarBridge.parseCreated(stdout) else {
            throw MailError("Google Calendar didn't say whether the event was added. It may be there, so check your calendar before trying again.")
        }
        return CreatedEvent(id: found.id, calendarID: Self.calendarID, accountEmail: account, webURL: found.url)
    }

    public func removeEvent(_ event: CreatedEvent) async throws {
        let calID = GoogleURLBuilder.encode(event.calendarID)
        let evID = GoogleURLBuilder.encode(event.id)
        let url = GoogleURLBuilder.url("\(GoogleCalendarSource.apiBase)/calendars/\(calID)/events/\(evID)", [("sendUpdates", "none")])
        _ = try await send(method: "DELETE", url: url, account: event.accountEmail, body: nil, failure: "Couldn't take the event off your calendar", allowAlreadyGone: true)
    }

    private func send(
        method: String,
        url: URL,
        account: String,
        body: Data?,
        failure: String,
        allowAlreadyGone: Bool = false
    ) async throws -> GoogleHTTPResponse {
        var token = try await auth.accessToken(for: account)
        var headers = ["Authorization": "Bearer \(token)", "Accept": "application/json"]
        if body != nil { headers["Content-Type"] = "application/json" }
        var response = try await http.send(GoogleHTTPRequest(method: method, url: url, headers: headers, body: body))
        if response.status == 401 {
            token = try await auth.accessToken(for: account, failedToken: token)
            headers["Authorization"] = "Bearer \(token)"
            response = try await http.send(GoogleHTTPRequest(method: method, url: url, headers: headers, body: body))
        }
        if response.isSuccess { return response }
        if allowAlreadyGone && (response.status == 404 || response.status == 410) { return response }
        let msg = ((try? JSONSerialization.jsonObject(with: response.body) as? [String: Any])?["error"] as? [String: Any])?["message"] as? String
        throw MailError(msg.map { "\(failure): \($0)" } ?? "\(failure) (HTTP \(response.status)).")
    }
}

/// Routes calendar add/undo to native GoogleCalendarBridge for native OAuth accounts, falling back to GogCalendarBridge for legacy gog accounts.
public struct HybridCalendarBridge: CalendarBridge {
    private let auth: GoogleAuth
    private let native: GoogleCalendarBridge
    private let legacy: GogCalendarBridge

    public init(auth: GoogleAuth, http: GoogleHTTPSending = GoogleURLSessionHTTP(), legacy: GogCalendarBridge = GogCalendarBridge()) {
        self.auth = auth
        self.native = GoogleCalendarBridge(auth: auth, http: http)
        self.legacy = legacy
    }

    public func addEvent(_ event: NewEvent) async throws -> CreatedEvent {
        if await auth.isSignedIn(event.accountEmail) {
            return try await native.addEvent(event)
        }
        return try await legacy.addEvent(event)
    }

    public func removeEvent(_ event: CreatedEvent) async throws {
        if await auth.isSignedIn(event.accountEmail) {
            try await native.removeEvent(event)
        } else {
            try await legacy.removeEvent(event)
        }
    }
}
