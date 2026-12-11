// Tests for reading a schema.org event out of JSON-LD: every block shape, bad blocks, each place form, and Sydney dates, times and quotes.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailEvents

struct StructuredEventTests {
    private let source = URL(string: "https://events.example.com/gig")!

    private func event(_ blocks: String...) -> BriefEvent? {
        StructuredEvent.event(in: blocks, source: source)
    }

    // MARK: Shapes

    @Test func readsATopLevelObject() {
        let found = event(#"{"@context":"https://schema.org","@type":"Event","name":"Open Day","startDate":"2026-12-01T10:30:00+11:00"}"#)
        #expect(found == BriefEvent(title: "Open Day", date: "2026-12-01", time: "10:30", quote: "Tuesday 1 December 2026, 10:30 am", source: source))
    }

    @Test func readsTheFirstEventInAnArray() {
        let found = event(#"[{"@type":"Organization","name":"Club"},{"@type":"Event","name":"First","startDate":"2026-12-02"},{"@type":"Event","name":"Second","startDate":"2026-12-03"}]"#)
        #expect(found?.title == "First")
    }

    @Test func readsAnEventInAGraph() {
        let found = event(#"{"@context":"https://schema.org","@graph":[{"@type":"WebPage","name":"Page"},{"@type":"Event","name":"In the graph","startDate":"2026-12-04"}]}"#)
        #expect(found?.title == "In the graph")
    }

    @Test func readsATypeList() {
        let found = event(#"{"@type":["Thing","Event"],"name":"Listed","startDate":"2026-12-05"}"#)
        #expect(found?.title == "Listed")
    }

    @Test(arguments: ["MusicEvent", "BusinessEvent", "EducationEvent", "https://schema.org/TheaterEvent", "schema:SportsEvent"])
    func readsKindsOfEvent(_ type: String) {
        let found = event(#"{"@type":"\#(type)","name":"Kind","startDate":"2026-12-06"}"#)
        #expect(found?.title == "Kind")
    }

    @Test func readsAnEventNestedInAPage() {
        let found = event(#"{"@type":"WebPage","name":"Page","mainEntity":{"@type":"Event","name":"Nested","startDate":"2026-12-07"}}"#)
        #expect(found?.title == "Nested")
    }

    @Test func prefersATopLevelEventOverANestedOne() {
        let found = event(#"[{"@type":"WebPage","mainEntity":{"@type":"Event","name":"Nested","startDate":"2026-12-07"}},{"@type":"Event","name":"Top","startDate":"2026-12-08"}]"#)
        #expect(found?.title == "Top")
    }

    @Test func skipsAnEventWithoutANameOrAStartDate() {
        let found = event(#"[{"@type":"Event","name":"No date"},{"@type":"Event","startDate":"2026-12-01"},{"@type":"Event","name":"Bad date","startDate":"soon"},{"@type":"Event","name":"Good","startDate":"2026-12-09"}]"#)
        #expect(found?.title == "Good")
    }

    @Test func skipsAMalformedBlockAndReadsTheGoodOneAfterIt() {
        let found = event(#"{"@type":"Event","name":"Broken" "startDate":}"#, #"{"@type":"Event","name":"Fine","startDate":"2026-12-10"}"#)
        #expect(found?.title == "Fine")
    }

    @Test func readsLenientJSON() {
        #expect(event("{\"@type\":\"Event\",\"name\":\"Trailing\",\"startDate\":\"2026-12-11\",}")?.title == "Trailing")
        #expect(event("{\"@type\":\"Event\",\"name\":\"Line\nbreak\",\"startDate\":\"2026-12-11\"}")?.title == "Line break")
        #expect(event("{\"@type\":\"Event\",\"name\":\"Tab\tand\r\nCRLF\",\"startDate\":\"2026-12-11\"}")?.title == "Tab and CRLF")
        #expect(event("<!-- {\"@type\":\"Event\",\"name\":\"Wrapped\",\"startDate\":\"2026-12-11\"} -->")?.title == "Wrapped")
        #expect(event("//<![CDATA[\n{\"@type\":\"Event\",\"name\":\"CDATA\",\"startDate\":\"2026-12-11\"}\n//]]>")?.title == "CDATA")
    }

    @Test func parseHandlesStrictJSON5AndLazyFlattening() {
        // Strict JSON succeeds on the first path (even with multi-line pretty formatting).
        let strict = StructuredEvent.parse("{\n  \"@type\": \"Event\",\n  \"name\": \"Strict\"\n}") as? [String: Any]
        #expect(strict?["name"] as? String == "Strict")

        // JSON5 (single quotes, trailing comma, comment) succeeds on the second path.
        let json5 = StructuredEvent.parse("{ /* comment */ '@type': 'Event', 'name': 'Five', }") as? [String: Any]
        #expect(json5?["name"] as? String == "Five")

        // Unescaped raw newline/tab inside a string requires the lazy flattening fallback.
        let unescaped = StructuredEvent.parse("{\"@type\":\"Event\",\"name\":\"Raw\nline\tbreak\"}") as? [String: Any]
        #expect(unescaped?["name"] as? String == "Raw line break")

        // Invalid JSON with no control whitespace short-circuits cleanly to nil.
        #expect(StructuredEvent.parse("{not valid json}") == nil)
    }

    @Test func noEventIsNil() {
        #expect(event(#"{"@type":"Organization","name":"Club"}"#, "not json at all", "") == nil)
    }

    @Test func theTitleIsOneTidyCappedLine() {
        let long = String(repeating: "Long ", count: 100)
        let found = event(#"{"@type":"Event","name":"Jazz &amp; Wine\n<b>Night</b>  \#(long)","startDate":"2026-12-12"}"#)
        let title = try? #require(found?.title)
        #expect(title?.hasPrefix("Jazz & Wine Night Long") == true)
        #expect((title?.count ?? 0) <= StructuredEvent.titleLimit)
        #expect(title?.contains("\n") == false)
    }

    // MARK: Places

    private func place(_ location: String) -> String? {
        event(#"{"@type":"Event","name":"E","startDate":"2026-12-01","location":\#(location)}"#)?.place
    }

    @Test func readsEachFormOfPlace() {
        #expect(place(#""Town Hall, Sydney""#) == "Town Hall, Sydney")
        #expect(place(#"{"@type":"Place","name":"City Recital Hall"}"#) == "City Recital Hall")
        #expect(place(#"{"@type":"Place","name":"City Recital Hall","address":"2 Angel Place, Sydney NSW 2000"}"#)
                == "City Recital Hall, 2 Angel Place, Sydney NSW 2000")
        #expect(place(#"{"@type":"Place","name":"Factory Theatre","address":{"@type":"PostalAddress","streetAddress":"105 Victoria Rd","addressLocality":"Marrickville","addressRegion":"NSW","postalCode":"2204","addressCountry":"AU"}}"#)
                == "Factory Theatre, 105 Victoria Rd, Marrickville, NSW 2204")
        #expect(place(#"{"@type":"Place","address":{"@type":"PostalAddress","streetAddress":"1 Macquarie St","addressLocality":"Sydney","addressCountry":{"@type":"Country","name":"Australia"}}}"#)
                == "1 Macquarie St, Sydney, Australia")
        #expect(place(#"{"@type":"Place","name":"The Venue","address":"The Venue, 5 Main St"}"#) == "The Venue, 5 Main St")
        #expect(place(#"{"@type":"VirtualLocation","url":"https://stream.example.com"}"#) == "Online")
        #expect(place(#"[{"@type":"VirtualLocation","url":"https://stream.example.com"},{"@type":"Place","name":"Hall"}]"#) == "Online")
        #expect(place(#"[{"@type":"Place"},{"@type":"Place","name":"Second Hall"}]"#) == "Second Hall")
        #expect(place(#"{"@type":"Place"}"#) == nil)
    }

    @Test func anOnlineEventWithNoLocationIsOnline() {
        let found = event(#"{"@type":"Event","name":"Webinar","startDate":"2026-12-01T10:00:00+11:00","eventAttendanceMode":"https://schema.org/OnlineEventAttendanceMode"}"#)
        #expect(found?.place == "Online")
    }

    // MARK: Dates

    @Test(arguments: [
        ("2026-11-30T23:30:00Z", "2026-12-01", "10:30"),        // summer: UTC+11, and the day rolls forward
        ("2026-11-30T14:00:00Z", "2026-12-01", "01:00"),
        ("2026-12-01T10:30:00+11:00", "2026-12-01", "10:30"),
        ("2026-12-01T07:30:00+08:00", "2026-12-01", "10:30"),
        ("2026-12-01T08:00:00-0500", "2026-12-02", "00:00"),
        ("2026-12-01T09:30+10", "2026-12-01", "10:30"),
        ("2026-06-15T00:30:00Z", "2026-06-15", "10:30"),        // winter: UTC+10
        ("2026-06-15T19:00:00.000+08:00", "2026-06-15", "21:00"),
        ("2026-06-14T14:00:00Z", "2026-06-15", "00:00"),
        ("2026-10-03T15:30:00Z", "2026-10-04", "01:30"),        // the night daylight saving starts
        ("2026-10-03T16:30:00Z", "2026-10-04", "03:30"),
        ("2026-12-01T18:00", "2026-12-01", "18:00"),            // no offset: as written
        ("2026-12-01 18:00:00", "2026-12-01", "18:00"),
    ])
    func convertsToSydneyTime(_ raw: String, _ day: String, _ time: String) {
        #expect(EventDates.parse(raw) == SydneyMoment(day: day, time: time))
    }

    @Test func aDateAloneIsAllDay() {
        let found = event(#"{"@type":"Event","name":"Fete","startDate":"2026-12-01","endDate":"2026-12-02"}"#)
        #expect(found?.date == "2026-12-01")
        #expect(found?.time == nil)
        #expect(found?.endTime == nil)
        #expect(found?.quote == "Tuesday 1 December 2026")
    }

    @Test(arguments: ["2026-02-30", "2026-13-01", "2026-12-01T25:00", "2026-12-01T10:60", "1 December 2026", "2026-12-01T10:30+15:00",
                      "12/01/2026", ""])
    func refusesDatesThatDoNotExistOrAreNotISO(_ raw: String) {
        #expect(EventDates.parse(raw) == nil)
    }

    @Test func quotesTheStartAsAPersonReadsIt() {
        #expect(EventDates.quote(SydneyMoment(day: "2026-12-01", time: "10:30")) == "Tuesday 1 December 2026, 10:30 am")
        #expect(EventDates.quote(SydneyMoment(day: "2026-12-01", time: "00:05")) == "Tuesday 1 December 2026, 12:05 am")
        #expect(EventDates.quote(SydneyMoment(day: "2026-12-01", time: "12:00")) == "Tuesday 1 December 2026, 12:00 pm")
        #expect(EventDates.quote(SydneyMoment(day: "2026-06-14", time: "19:45")) == "Sunday 14 June 2026, 7:45 pm")
        #expect(EventDates.quote(SydneyMoment(day: "2026-10-04", time: nil)) == "Sunday 4 October 2026")
    }

    @Test func keepsAnEndLaterTheSameDay() {
        let found = event(#"{"@type":"Event","name":"Talk","startDate":"2026-12-01T09:00:00Z","endDate":"2026-12-01T10:30:00Z"}"#)
        #expect(found?.time == "20:00")
        #expect(found?.endTime == "21:30")
    }

    @Test func dropsAnEndOnAnotherDayOrBeforeTheStart() {
        let overnight = event(#"{"@type":"Event","name":"Party","startDate":"2026-12-01T21:00:00+11:00","endDate":"2026-12-02T02:00:00+11:00"}"#)
        #expect(overnight?.time == "21:00")
        #expect(overnight?.endTime == nil)
        // Same UTC day, but the end falls on the next Sydney day.
        let rolled = event(#"{"@type":"Event","name":"Late","startDate":"2026-12-01T10:00:00Z","endDate":"2026-12-01T14:00:00Z"}"#)
        #expect(rolled?.date == "2026-12-01")
        #expect(rolled?.endTime == nil)
        let backwards = event(#"{"@type":"Event","name":"Odd","startDate":"2026-12-01T10:00","endDate":"2026-12-01T09:00"}"#)
        #expect(backwards?.endTime == nil)
        let allDay = event(#"{"@type":"Event","name":"Day","startDate":"2026-12-01","endDate":"2026-12-01T17:00"}"#)
        #expect(allDay?.endTime == nil)
    }
}
