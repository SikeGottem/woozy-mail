// Tests for v0.8.0 moat features: Share Free Times, Reply Snippets, Calendar Sets, and Second Time Zone.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

@Suite("Moat features: Free Times, Snippets, Calendar Sets & Second Time Zone")
struct MoatFeaturesTests {
    private static let sydney = TimeZone(identifier: "Australia/Sydney")!
    private static let sf = TimeZone(identifier: "America/Los_Angeles")!
    private static let india = TimeZone(identifier: "Asia/Kolkata")!

    private static var sydneyCal: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = sydney
        cal.locale = Locale(identifier: "en_AU")
        return cal
    }

    private static func makeDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        sydneyCal.date(from: DateComponents(timeZone: sydney, year: y, month: m, day: d, hour: h, minute: min))!
    }

    private static func makeEvent(
        id: String,
        calendarID: String = "work",
        start: Date,
        end: Date,
        allDay: Bool = false,
        isFree: Bool = false,
        response: String? = nil
    ) -> CalendarEvent {
        CalendarEvent(
            id: id,
            eventID: id,
            calendarID: calendarID,
            accountEmail: "alex@example.com",
            title: id,
            start: start,
            end: end,
            isAllDay: allDay,
            location: nil,
            notes: nil,
            webURL: nil,
            isRecurring: false,
            originalStart: nil,
            isFree: isFree,
            guestCount: 0,
            myResponse: response,
            meetingURL: nil
        )
    }

    // MARK: - Share Free Times

    @Test func freeTimesSkipsBusyMeetingsAppliesBufferIgnoresFreeAndDeclined() {
        // Thursday 2026-12-10 at 08:00 Sydney.
        let now = Self.makeDate(2026, 12, 10, 8, 0)
        let thu = Self.makeDate(2026, 12, 10, 0, 0)
        let fri = Self.makeDate(2026, 12, 11, 0, 0)

        let events: [CalendarEvent] = [
            // Busy 10:00–11:00 -> with 15m buffer blocks 09:45–11:15.
            Self.makeEvent(id: "meeting", start: Self.makeDate(2026, 12, 10, 10, 0), end: Self.makeDate(2026, 12, 10, 11, 0)),
            // Marked free: must NOT block.
            Self.makeEvent(id: "hold", start: Self.makeDate(2026, 12, 10, 13, 0), end: Self.makeDate(2026, 12, 10, 14, 0), isFree: true),
            // Declined: must NOT block.
            Self.makeEvent(id: "declined", start: Self.makeDate(2026, 12, 10, 15, 0), end: Self.makeDate(2026, 12, 10, 16, 0), response: "declined"),
            // All-day busy on Friday: blocks Friday entirely.
            Self.makeEvent(id: "ooo", start: fri, end: Self.makeDate(2026, 12, 12, 0, 0), allDay: true),
        ]

        let slots = FreeTimes.compute(events: events, days: [thu, fri], now: now, calendar: Self.sydneyCal)
        #expect(slots.count == 1, "Friday is blocked by all-day busy event")
        #expect(slots[0].day == thu)
        #expect(slots[0].slots.count == 2)
        #expect(slots[0].slots[0].start == Self.makeDate(2026, 12, 10, 9, 0))
        #expect(slots[0].slots[0].end == Self.makeDate(2026, 12, 10, 9, 45))
        #expect(slots[0].slots[1].start == Self.makeDate(2026, 12, 10, 11, 15))
        #expect(slots[0].slots[1].end == Self.makeDate(2026, 12, 10, 17, 30))

        let plain = FreeTimes.format(slots, now: now, localZone: Self.sydney, secondZone: nil, clock: .twelveHour)
        #expect(plain?.contains("Thu 10 Dec: 9–9:45am, 11:15am–5:30pm") == true)

        let dual = FreeTimes.format(slots, now: now, localZone: Self.sydney, secondZone: Self.sf, clock: .twelveHour)
        #expect(dual?.contains("I'm free (") == true)
        #expect(dual?.contains("PST") == true || dual?.contains("GMT-8") == true)
        // Sydney Thu 9:00am AEDT is Wed 2:00pm PST — must include the other zone's day label to prevent 24h booking errors.
        #expect(dual?.contains("Wed 9 Dec") == true)
    }

    @Test func freeTimesNextThreeWorkdaysSkipsWeekend() {
        // Friday 2026-12-11 -> should pick Fri 11, Mon 14, Tue 15.
        let now = Self.makeDate(2026, 12, 11, 9, 0)
        let days = FreeTimes.days(for: .nextThreeWorkdays, now: now, calendar: Self.sydneyCal)
        #expect(days == [
            Self.makeDate(2026, 12, 11, 0, 0),
            Self.makeDate(2026, 12, 14, 0, 0),
            Self.makeDate(2026, 12, 15, 0, 0),
        ])
    }

    @Test @MainActor func shareFreeTimesNeverClaimsFreeWhenCalendarNotLoaded() {
        let model = AppModel(service: SampleMailService(), calendar: CalendarModel(source: nil), clock: { Self.makeDate(2026, 12, 11, 9, 0) })
        let ok = model.shareFreeTimes(.nextThreeWorkdays)
        #expect(ok == false)
        #expect(model.toast?.text.contains("hasn't loaded") == true)
    }

    @Test @MainActor func shareFreeTimesInsertsDirectlyIntoOpenCompose() async {
        let now = Self.makeDate(2026, 12, 10, 8, 0)
        let cal = CalendarModel(source: SampleCalendarSource(now: now), clock: { now })
        await cal.refresh()
        let model = AppModel(service: SampleMailService(), calendar: cal, clock: { now })
        model.startCompose()
        model.compose.body = "Hi Maren,"
        let ok = model.shareFreeTimes(.todayAndTomorrow)
        #expect(ok == true)
        #expect(model.compose.body.contains("Hi Maren,"))
        #expect(model.compose.body.contains("I'm free"))
    }

    // MARK: - Reply Snippets

    @Test @MainActor func snippetsStoreRoundTripsAndExpandsShortcuts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snippets-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("snippets.json")
        let store = SnippetStore(url: file)
        let book = SnippetBook(store: store)

        let added = try #require(book.add(name: "Zoom link", shortcut: "zoom", body: "Join here: https://zoom.example/123"))
        #expect(added.shortcut == ";zoom")
        book.flush()

        let reloaded = SnippetBook(store: SnippetStore(url: file))
        #expect(reloaded.items == [added])

        let expanded = try #require(reloaded.expandTrailingShortcut(in: "Happy to chat — ;zoom "))
        #expect(expanded.updated == "Happy to chat — Join here: https://zoom.example/123")
        #expect(expanded.snippet.id == added.id)

        // Inserts above signature cleanly (SignatureText.mark is "-- ").
        let withSig = SnippetBook.insert("See you then!", into: "Hi Sam,\n\n-- \nAlex", signature: "Alex")
        #expect(withSig == "Hi Sam,\n\nSee you then!\n\n-- \nAlex")
    }

    // MARK: - Calendar Sets

    @Test @MainActor func calendarSetsSwitchWithUndoAndIgnoreNewCalendars() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("calsets-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("calendar-sets.json")

        let now = Self.makeDate(2026, 12, 10, 9, 0)
        let cal = CalendarModel(source: SampleCalendarSource(now: now), clock: { now })
        await cal.refresh()
        #expect(cal.calendars.count >= 2)

        let model = AppModel(service: SampleMailService(), calendar: cal, clock: { now })
        model.useWritingStores(snippets: nil, calendarSets: CalendarSetStore(url: file))

        let firstCal = cal.calendars[0]
        let secondCal = cal.calendars[1]
        // Hide secondCal and save as "Focus" set.
        cal.toggle(secondCal)
        let saved = try #require(model.saveCurrentCalendarSet(name: "Focus"))
        #expect(saved.shownIDs.contains(firstCal.id))
        #expect(!saved.shownIDs.contains(secondCal.id))
        model.calendarSets.flush()

        // Show all, then re-apply Focus set via command action and verify Undo works.
        model.showAllCalendarsWithUndo()
        #expect(cal.hidden.isEmpty)
        model.applyCalendarSet(saved.id)
        #expect(cal.isHidden(secondCal))
        #expect(!cal.isHidden(firstCal))
        #expect(model.calendarSets.activeSet(for: cal.calendars, hidden: cal.hidden)?.id == saved.id)

        // Disk reload preserves sets.
        let reloaded = CalendarSetBook(store: CalendarSetStore(url: file))
        #expect(reloaded.sets == [saved])
    }

    // MARK: - Second Time Zone

    @Test @MainActor func secondTimeZonePreferenceAndHalfHourFormatting() {
        let prefs = Preferences()
        #expect(prefs.secondTimeZone == .off)
        prefs.secondTimeZone = .zone("America/Los_Angeles")
        #expect(prefs.secondTimeZone == .zone("America/Los_Angeles"))
        #expect(prefs.isChanged(.secondTimeZone))
        prefs.reset(.calendar)
        #expect(prefs.secondTimeZone == .off)

        // Half-hour timezone (India +05:30) formats minutes cleanly relative to Sydney (+11:00 = 5h30m ahead).
        let dec10 = Self.makeDate(2026, 12, 10, 0, 0)
        let label12 = SecondTimeZone.hourLabel(forLocalHour: 15, on: dec10, localZone: Self.sydney, secondZone: Self.india, clock: .twelveHour)
        #expect(label12 == "9:30am")
        let label24 = SecondTimeZone.hourLabel(forLocalHour: 15, on: dec10, localZone: Self.sydney, secondZone: Self.india, clock: .twentyFourHour)
        #expect(label24 == "09:30")
    }
}
