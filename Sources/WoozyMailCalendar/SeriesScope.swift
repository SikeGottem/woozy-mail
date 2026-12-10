// Which occurrences of a repeating event a change or delete reaches (only this one, this and following, all), and what a source that can only reach one occurrence does.
import Foundation
import WoozyMailCore

/// How far a change to one occurrence of a repeating event goes. gog's `--scope` takes the raw values.
public enum SeriesScope: String, CaseIterable, Hashable, Sendable {
    /// Only this occurrence.
    case single
    /// This occurrence and every one after it: the series is cut before it and carries on from it.
    case future
    /// Every occurrence, earlier ones included.
    case all

    /// The words on the choice: "Only this event", "This and following", "All events".
    public var words: String {
        switch self {
        case .single: "Only this event"
        case .future: "This and following"
        case .all: "All events"
        }
    }
}

public extension CalendarSource {
    /// Only this occurrence, unless the source says it can reach more.
    func scopes(for event: CalendarEvent) -> [SeriesScope] { [.single] }

    func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent {
        guard scope == .single || !event.isRecurring else { throw MailError("Only this one event can be changed here.") }
        return try await update(event, to: draft)
    }

    func delete(_ event: CalendarEvent, scope: SeriesScope) async throws {
        guard scope == .single || !event.isRecurring else { throw MailError("Only this one event can be deleted here.") }
        try await delete(event)
    }
}

public extension CalendarEvent {
    /// True when `other` is an occurrence of the same repeating series as this one.
    func isSameSeries(as other: CalendarEvent) -> Bool {
        guard let series = seriesID, !series.isEmpty else { return false }
        return other.seriesID == series && other.calendarID == calendarID
    }

    /// Whether a change or delete of this occurrence with `scope` reaches `other` (this one always included).
    func reaches(_ other: CalendarEvent, scope: SeriesScope) -> Bool {
        if other.id == id { return true }
        switch scope {
        case .single: return false
        case .future: return isSameSeries(as: other) && other.start >= start
        case .all: return isSameSeries(as: other)
        }
    }
}
