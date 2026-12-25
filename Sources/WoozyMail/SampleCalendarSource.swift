// Made-up calendars and a made-up week of events for --demo and the picture modes, so the calendar can be shown without touching a real one.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

/// Three calendars and a believable week around `now`. Created, changed and deleted events live in memory only.
final class SampleCalendarSource: CalendarSource, @unchecked Sendable {
    static let account = "alex@woozy.example"
    static let personal = CalendarInfo(id: account, accountEmail: account, title: "Personal", colorHex: "#3478f6", canEdit: true, isPrimary: true)
    static let uni = CalendarInfo(id: "northfield", accountEmail: account, title: "Northfield", colorHex: "#0f9d8f", canEdit: false)
    static let freelance = CalendarInfo(id: "freelance", accountEmail: SampleMailService.freelance.email, title: "Freelance", colorHex: "#8e5bd9", canEdit: true)

    private let lock = NSLock()
    private var events: [CalendarEvent] = []
    private var counter = 0
    private var failure: String?

    /// Makes every fetch fail with `reason` (nil to stop), for the picture of a failed fetch.
    func failFetches(_ reason: String?) { lock.withLock { failure = reason } }

    private struct Unreachable: LocalizedError {
        var reason: String
        var errorDescription: String? { reason }
    }

    init(now: Date) {
        let calendar = LocalTime.calendar
        let monday = CalendarModel.monday(of: now)
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let date = calendar.date(byAdding: .day, value: day, to: monday) ?? monday
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
        }
        func add(_ info: CalendarInfo, _ title: String, _ start: Date, _ end: Date, place: String? = nil, notes: String? = nil,
                 allDay: Bool = false, repeats: Bool = false, guests: Int = 0, response: String? = nil, free: Bool = false, meet: String? = nil) {
            counter += 1
            let id = "cal-\(counter)"
            events.append(CalendarEvent(id: "\(info.id)/\(id)", eventID: id, calendarID: info.id, accountEmail: Self.account, title: title,
                                        start: start, end: end, isAllDay: allDay, location: place, notes: notes,
                                        webURL: URL(string: "https://calendar.example/event/\(id)"), isRecurring: repeats,
                                        originalStart: nil, isFree: free, guestCount: guests,
                                        myResponse: response ?? (guests > 0 ? "accepted" : nil), meetingURL: meet.flatMap(URL.init(string:)),
                                        seriesID: repeats ? "series-\(info.id)-\(title)" : nil))
        }
        for week in [-1, 0, 1] {
            let shift = week * 7
            add(Self.uni, "Economics lecture", at(shift, 10), at(shift, 12), place: "Theatre A", repeats: true)
            add(Self.uni, "Design studio", at(shift + 1, 13), at(shift + 1, 16), place: "Studio 2", repeats: true)
            add(Self.uni, "Economics tutorial", at(shift + 2, 9), at(shift + 2, 10, 30), place: "Room G04", repeats: true)
            add(Self.personal, "Gym", at(shift, 7), at(shift, 8), repeats: true)
            add(Self.personal, "Gym", at(shift + 2, 7), at(shift + 2, 8), repeats: true)
            add(Self.personal, "Gym", at(shift + 4, 7), at(shift + 4, 8), repeats: true)
        }
        add(Self.freelance, "Fernhill rebrand check-in", at(1, 10), at(1, 10, 45), place: "Google Meet", notes: "Signage proof, colour swatches, next invoice.", guests: 2)
        add(Self.freelance, "Juniper December shoot", at(2, 14), at(2, 16, 30), place: "Nadia's studio, Surry Hills")
        // Played online, so it has a Meet link: Join shows on its card.
        add(Self.personal, "Tidepool playtest with Kofi and Marek", at(3, 16), at(3, 17, 30), notes: "New map, shop icons.",
            meet: "https://meet.google.com/piz-uki-test")
        add(Self.freelance, "Draft Juniper posts", at(3, 13), at(3, 15))
        add(Self.personal, "Dinner at Jonah's", at(4, 18, 30), at(4, 21), place: "Bronte")
        add(Self.personal, "Surf with Jonah", at(5, 6, 30), at(5, 8, 30), place: "Maroubra")
        add(Self.personal, "Cookout", at(5, 12), at(5, 15))
        // One of each answer the grid draws differently: not answered yet, maybe, declined, and time kept free.
        add(Self.personal, "Marek's birthday drinks", at(4, 16), at(4, 18), place: "The Coogee Pavilion", guests: 6, response: "tentative")
        add(Self.freelance, "Design meetup", at(2, 18), at(2, 19, 30), place: "Fishburners", guests: 30, response: "declined")
        add(Self.freelance, "Hold for Fernhill follow-up", at(1, 15), at(1, 16), free: true)
        add(Self.personal, "Family lunch", at(6, 12, 30), at(6, 14), place: "Chatswood")
        add(Self.freelance, "Fernhill invoice due", at(4, 0), at(5, 0), allDay: true)
        add(Self.uni, "Census date", at(8, 0), at(9, 0), allDay: true)
    }

    /// More events in one go (SampleCrowd), for measuring.
    func addCrowd(_ more: [CalendarEvent]) { lock.withLock { events += more } }

    func calendars() async throws -> [CalendarInfo] {
        if let reason = lock.withLock({ failure }) { throw Unreachable(reason: reason) }
        return [Self.personal, Self.uni, Self.freelance]
    }

    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        let ids = Set(calendars.map(\.id))
        return lock.withLock { events.filter { ids.contains($0.calendarID) && $0.start < to && $0.end > from } }
            .sorted { $0.start != $1.start ? $0.start < $1.start : $0.title < $1.title }
    }

    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent {
        lock.withLock {
            counter += 1
            let id = "cal-\(counter)"
            let event = CalendarEvent(id: "\(calendar.id)/\(id)", eventID: id, calendarID: calendar.id, accountEmail: Self.account, title: draft.title,
                                      start: draft.start, end: draft.end, isAllDay: draft.isAllDay, location: draft.location.isEmpty ? nil : draft.location,
                                      notes: draft.notes.isEmpty ? nil : draft.notes, webURL: nil, isRecurring: draft.repeatRule != nil, originalStart: nil,
                                      isFree: draft.showAsFree, guestCount: 0, myResponse: nil,
                                      meetingURL: draft.withMeet ? URL(string: "https://meet.google.com/new-\(id)") : nil)
            events.append(event)
            return event
        }
    }

    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent {
        lock.withLock {
            var changed = event
            changed.title = draft.title
            changed.start = draft.start
            changed.end = draft.end
            changed.isAllDay = draft.isAllDay
            changed.location = draft.location.isEmpty ? nil : draft.location
            changed.notes = draft.notes.isEmpty ? nil : draft.notes
            changed.isFree = draft.showAsFree
            events.removeAll { $0.id == event.id }
            events.append(changed)
            return changed
        }
    }

    func delete(_ event: CalendarEvent) async throws {
        lock.withLock { events.removeAll { $0.id == event.id } }
    }

    /// The answer, kept in memory on the event (and every time of its series when asked).
    func respond(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool) async throws {
        lock.withLock {
            for index in events.indices where events[index].id == event.id
                || (wholeSeries && event.recurringEventID != nil && events[index].recurringEventID == event.recurringEventID) {
                events[index].myResponse = answer.rawValue
            }
        }
    }

    /// A repeating sample event can be changed or deleted one, from one on, or all at once, in memory.
    func scopes(for event: CalendarEvent) -> [SeriesScope] {
        event.isRecurring && event.seriesID != nil ? [.single, .future, .all] : [.single]
    }

    func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent {
        guard scope != .single else { return try await update(event, to: draft) }
        return lock.withLock {
            events = events.map { event.reaches($0, scope: scope) ? CalendarModel.applying(draft, from: event, to: $0) : $0 }
            return CalendarModel.applying(draft, from: event, to: event)
        }
    }

    func delete(_ event: CalendarEvent, scope: SeriesScope) async throws {
        lock.withLock { events.removeAll { event.reaches($0, scope: scope) } }
    }

    /// An event the sample mail added, so it is still there after the next fetch.
    func add(_ event: CalendarEvent) {
        lock.withLock { if !events.contains(where: { $0.eventID == event.eventID }) { events.append(event) } }
    }

    func remove(eventID: String) {
        lock.withLock { events.removeAll { $0.eventID == eventID } }
    }
}
