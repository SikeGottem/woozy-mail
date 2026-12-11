// Tests direct Google Calendar REST API v3 source and bridge (pagination, partial failure isolation, create/update/retime/delete/respond, 401 refresh retry, HybridCalendarBridge routing, and email Add-to-calendar with sendUpdates=none).
import Foundation
import Testing
@testable import WoozyMailCalendar
import WoozyMailCore
@testable import WoozyMailGmail

private final class MockCalendarHTTP: GoogleHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private let handler: @Sendable (GoogleHTTPRequest) -> GoogleHTTPResponse
    private var log: [GoogleHTTPRequest] = []

    init(_ handler: @escaping @Sendable (GoogleHTTPRequest) -> GoogleHTTPResponse) {
        self.handler = handler
    }

    var requests: [GoogleHTTPRequest] { lock.withLock { log } }

    func send(_ request: GoogleHTTPRequest) async throws -> GoogleHTTPResponse {
        lock.withLock { log.append(request) }
        return handler(request)
    }
}

private final class RecordingCalendarRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []
    private let stdout: String

    init(stdout: String) { self.stdout = stdout }
    var calls: [[String]] { lock.withLock { recorded } }

    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { recorded.append(arguments) }
        return ShellResult(status: 0, stdout: stdout, stderr: "")
    }
}

@Suite struct GoogleCalendarAPITests {
    private func makeAuth(http: GoogleHTTPSending, tokens: [String: String] = ["ethan@gmail.com": "RT-cal"]) -> GoogleAuth {
        let store = InMemoryGoogleTokenStore(tokens)
        return GoogleAuth(client: GoogleOAuthClient(clientID: "123.apps.googleusercontent.com", clientSecret: "sec"), http: http, store: store)
    }

    @Test func listsCalendarsReadsCreatesAndDeletesEvents() async throws {
        let http = MockCalendarHTTP { req in
            let url = req.url.absoluteString
            if url.contains("/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-cal","expires_in":3600}"#)
            }
            if url.contains("/calendarList") {
                return GoogleHTTPResponse(status: 200, json: ##"{"items":[{"id":"ethan@gmail.com","summary":"Primary","primary":true,"accessRole":"owner","selected":true,"backgroundColor":"#3b82f6"}]}"##)
            }
            if req.method == "GET", url.contains("/events?") {
                return GoogleHTTPResponse(status: 200, json: #"{"items":[{"id":"ev-1","summary":"Gym","start":{"dateTime":"2026-12-12T08:00:00+11:00"},"end":{"dateTime":"2026-12-12T09:00:00+11:00"}}]}"#)
            }
            if req.method == "POST", url.contains("/events?") {
                #expect(url.contains("sendUpdates=none"))
                return GoogleHTTPResponse(status: 200, json: #"{"id":"ev-2","summary":"Design Review","start":{"dateTime":"2026-12-12T10:00:00+11:00"},"end":{"dateTime":"2026-12-12T11:00:00+11:00"}}"#)
            }
            if req.method == "DELETE", url.contains("/events/ev-2") {
                return GoogleHTTPResponse(status: 204, json: "")
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let source = GoogleCalendarSource(accountEmail: "ethan@gmail.com", auth: makeAuth(http: http), http: http)
        let calendars = try await source.calendars()
        #expect(calendars.count == 1)
        #expect(calendars[0].isPrimary && calendars[0].canEdit)

        let from = Date(timeIntervalSince1970: 1_796_900_000)
        let to = from.addingTimeInterval(7 * 86400)
        let events = try await source.events(in: calendars, from: from, to: to)
        #expect(events.map(\.title) == ["Gym"])

        let created = try await source.create(
            EventDraft(title: "Design Review", start: from.addingTimeInterval(3600), end: from.addingTimeInterval(7200)),
            in: calendars[0]
        )
        #expect(created.eventID == "ev-2")

        try await source.delete(created)
        #expect(http.requests.contains { $0.method == "DELETE" && $0.url.absoluteString.contains("/events/ev-2") })
    }

    @Test func paginatesCalendarsAndIsolatesPartialCalendarFailures() async throws {
        let http = MockCalendarHTTP { req in
            let url = req.url.absoluteString
            if url.contains("/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-page","expires_in":3600}"#)
            }
            if url.contains("/calendarList") {
                if url.contains("pageToken=p2") {
                    return GoogleHTTPResponse(status: 200, json: ##"{"items":[{"id":"work@group.calendar.google.com","summary":"Work","accessRole":"writer","selected":true,"backgroundColor":"#16a34a"}]}"##)
                }
                return GoogleHTTPResponse(status: 200, json: ##"{"items":[{"id":"ethan@gmail.com","summary":"Primary","primary":true,"accessRole":"owner","selected":true,"backgroundColor":"#3b82f6"}],"nextPageToken":"p2"}"##)
            }
            if url.contains("/calendars/ethan%40gmail.com/events") {
                return GoogleHTTPResponse(status: 200, json: #"{"items":[{"id":"ev-ok","summary":"Standup","start":{"dateTime":"2026-12-12T09:00:00+11:00"},"end":{"dateTime":"2026-12-12T09:30:00+11:00"}}]}"#)
            }
            if url.contains("/calendars/work%40group.calendar.google.com/events") {
                return GoogleHTTPResponse(status: 503, json: #"{"error":{"message":"Backend temporarily unavailable"}}"#)
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let source = GoogleCalendarSource(accountEmail: "ethan@gmail.com", auth: makeAuth(http: http), http: http)
        let calendars = try await source.calendars()
        #expect(calendars.map(\.id) == ["ethan@gmail.com", "work@group.calendar.google.com"])

        let from = Date(timeIntervalSince1970: 1_796_900_000)
        let to = from.addingTimeInterval(7 * 86400)
        let batch = try await source.fetchEvents(in: calendars, from: from, to: to)
        #expect(batch.events.map(\.title) == ["Standup"])
        #expect(batch.succeededCalendarIDs == ["ethan@gmail.com"])
        #expect(batch.failedCalendarIDs == ["work@group.calendar.google.com"])
        #expect(batch.firstError?.contains("Backend temporarily unavailable") == true)
    }

    @Test func createsWithOptionsUpdatesRetimesRespondsAndTolerates410Delete() async throws {
        final class RetryState: @unchecked Sendable {
            private let lock = NSLock()
            private var tokenCount = 0
            private var failedOnce = false
            func nextToken() -> Int { lock.withLock { tokenCount += 1; return tokenCount } }
            func consumeInitial401() -> Bool {
                lock.withLock {
                    if !failedOnce { failedOnce = true; return true }
                    return false
                }
            }
        }
        let state = RetryState()
        let http = MockCalendarHTTP { req in
            let url = req.url.absoluteString
            if url.contains("/token") {
                let n = state.nextToken()
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-\#(n)","expires_in":3600}"#)
            }
            if req.method == "POST", url.contains("/events?") {
                // Verify 401 triggers coalesced refresh + retry.
                if state.consumeInitial401() {
                    return GoogleHTTPResponse(status: 401, json: #"{"error":{"message":"Expired"}}"#)
                }
                #expect(url.contains("sendUpdates=none"))
                #expect(url.contains("conferenceDataVersion=1"))
                #expect(req.bodyString.contains("RRULE:FREQ=WEEKLY"))
                #expect(req.bodyString.contains("hangoutsMeet"))
                #expect(req.bodyString.contains("transparent"))
                #expect(!req.bodyString.contains("attendees"))
                return GoogleHTTPResponse(status: 200, json: #"{"id":"ev-meet","summary":"Weekly Sync","start":{"dateTime":"2026-12-12T10:00:00+11:00"},"end":{"dateTime":"2026-12-12T11:00:00+11:00"},"hangoutLink":"https://meet.google.com/abc-defg-hij","transparency":"transparent"}"#)
            }
            if req.method == "PATCH", url.contains("/events/ev-meet") {
                return GoogleHTTPResponse(status: 200, json: #"{"id":"ev-meet","summary":"Updated Sync","start":{"dateTime":"2026-12-12T11:00:00+11:00"},"end":{"dateTime":"2026-12-12T12:00:00+11:00"}}"#)
            }
            if req.method == "GET", url.contains("/events/inv-1") {
                // Includes a bogus numeric `"self": 1` on another attendee to verify Bool/NSNumber safety.
                return GoogleHTTPResponse(status: 200, json: #"{"id":"inv-1","attendees":[{"email":"boss@example.com","self":1,"responseStatus":"accepted"},{"email":"Ethan@Gmail.com","self":true,"responseStatus":"needsAction"}]}"#)
            }
            if req.method == "PATCH", url.contains("/events/inv-1") {
                return GoogleHTTPResponse(status: 200, json: #"{"id":"inv-1"}"#)
            }
            if req.method == "DELETE", url.contains("/events/ev-meet") {
                return GoogleHTTPResponse(status: 410, json: #"{"error":{"message":"Resource has been deleted"}}"#)
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let source = GoogleCalendarSource(accountEmail: "ethan@gmail.com", auth: makeAuth(http: http), http: http)
        let cal = CalendarInfo(id: "primary", accountEmail: "ethan@gmail.com", title: "Primary")
        let start = Date(timeIntervalSince1970: 1_797_030_000)
        let end = start.addingTimeInterval(3600)

        let created = try await source.create(
            EventDraft(
                title: "Weekly Sync",
                start: start,
                end: end,
                location: "Room 4",
                notes: "Agenda",
                repeatRule: .weekly,
                reminder: .tenMinutes,
                withMeet: true,
                showAsFree: true
            ),
            in: cal
        )
        #expect(created.eventID == "ev-meet")
        #expect(created.meetingURL?.absoluteString == "https://meet.google.com/abc-defg-hij")
        #expect(created.isFree)

        let retimed = try await source.retime(created, start: start.addingTimeInterval(3600), end: end.addingTimeInterval(3600))
        #expect(retimed.title == "Updated Sync")

        let inviteEvent = CalendarEvent(
            id: "primary/inv-1", eventID: "inv-1", calendarID: "primary",
            accountEmail: "ethan@gmail.com", title: "Invite", start: start, end: end, isAllDay: false
        )
        try await source.respond(inviteEvent, answer: .accepted, wholeSeries: false)
        let patchInvite = try #require(http.requests.last { $0.method == "PATCH" && $0.url.absoluteString.contains("/events/inv-1") })
        let patchedObj = try #require(try JSONSerialization.jsonObject(with: patchInvite.body ?? Data()) as? [String: Any])
        let patchedAttendees = try #require(patchedObj["attendees"] as? [[String: Any]])
        let boss = try #require(patchedAttendees.first { ($0["email"] as? String) == "boss@example.com" })
        let me = try #require(patchedAttendees.first { ($0["email"] as? String) == "Ethan@Gmail.com" })
        #expect(boss["responseStatus"] as? String == "accepted")
        #expect(me["responseStatus"] as? String == "accepted")

        // 410 Resource has been deleted is tolerated cleanly on delete.
        try await source.delete(created)
    }

    @Test func bridgeAddsAndRemovesEventWithNoNotifications() async throws {
        let http = MockCalendarHTTP { req in
            if req.url.absoluteString.contains("/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-cal","expires_in":3600}"#)
            }
            if req.method == "POST" {
                #expect(req.url.absoluteString.contains("sendUpdates=none"))
                #expect(!req.bodyString.contains("attendees"))
                return GoogleHTTPResponse(status: 200, json: #"{"id":"bridge-1","htmlLink":"https://calendar.google.com/event?eid=1"}"#)
            }
            if req.method == "DELETE" {
                return GoogleHTTPResponse(status: 204, json: "")
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let bridge = GoogleCalendarBridge(auth: makeAuth(http: http), http: http)
        let created = try await bridge.addEvent(NewEvent(
            event: BriefEvent(title: "Lunch with Sam", date: "2026-12-15", time: "12:30", endTime: "13:30", place: "Cafe", quote: "Lunch at 12:30"),
            accountEmail: "ethan@gmail.com",
            notes: "From email"
        ))
        #expect(created.id == "bridge-1")
        #expect(created.webURL?.host == "calendar.google.com")

        try await bridge.removeEvent(created)
        #expect(http.requests.contains { $0.method == "DELETE" && $0.url.absoluteString.contains("/events/bridge-1") })
    }

    @Test func hybridCalendarBridgeRoutesNativeOAuthToRESTAndLegacyToGog() async throws {
        let http = MockCalendarHTTP { req in
            if req.url.absoluteString.contains("/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-native","expires_in":3600}"#)
            }
            if req.method == "POST" {
                return GoogleHTTPResponse(status: 200, json: #"{"id":"native-ev-1"}"#)
            }
            return GoogleHTTPResponse(status: 204, json: "")
        }
        let gogRunner = RecordingCalendarRunner(stdout: #"{"id":"gog-ev-1"}"#)
        let auth = makeAuth(http: http, tokens: ["native@gmail.com": "RT-native"])
        let hybrid = HybridCalendarBridge(
            auth: auth,
            http: http,
            legacy: GogCalendarBridge(runner: gogRunner, gogPath: "/fake/gog")
        )

        let nativeCreated = try await hybrid.addEvent(NewEvent(
            event: BriefEvent(title: "Native Event", date: "2026-12-18", quote: "Dec 18"),
            accountEmail: "native@gmail.com",
            notes: ""
        ))
        #expect(nativeCreated.id == "native-ev-1")
        #expect(gogRunner.calls.isEmpty)

        let legacyCreated = try await hybrid.addEvent(NewEvent(
            event: BriefEvent(title: "Legacy Event", date: "2026-12-19", quote: "Dec 19"),
            accountEmail: "legacy@gmail.com",
            notes: ""
        ))
        #expect(legacyCreated.id == "gog-ev-1")
        #expect(gogRunner.calls.count == 1)
    }
}
