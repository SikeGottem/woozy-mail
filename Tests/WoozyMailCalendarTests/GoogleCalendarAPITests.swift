// Tests direct Google Calendar REST API v3 source and bridge (listing calendars, reading/creating/updating/deleting/responding to events, and email Add-to-calendar with sendUpdates=none).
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

@Suite struct GoogleCalendarAPITests {
    private func makeAuth(http: GoogleHTTPSending) -> GoogleAuth {
        let store = InMemoryGoogleTokenStore(["ethan@gmail.com": "RT-cal"])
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
}
