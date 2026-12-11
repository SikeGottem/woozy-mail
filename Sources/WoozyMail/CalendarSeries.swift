// Changing or deleting one occurrence of a repeating event: the form asks which events (only this one, this and following, all of them), then writes with that scope.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

extension CalendarModel {
    /// The question the form asks on Save or Delete of one occurrence of a repeating event, with the answers Google Calendar can
    /// take for it, in order.
    struct SeriesQuestion: Equatable {
        var deleting: Bool
        var scopes: [SeriesScope]

        /// "Change which events?" or "Delete which events?".
        var words: String { deleting ? "Delete which events?" : "Change which events?" }

        /// Said under the answers only when one of them can't be taken back: a change to more than this one rewrites the series
        /// at once. A delete always waits out its Undo time, so it has no such line.
        var note: String? {
            guard !deleting, scopes.contains(where: { $0 != .single }) else { return nil }
            return "A change to more than this one can't be undone."
        }

        /// The note after a delete: "Deleted Gym", "Deleted Gym and the ones after it", "Deleted every Gym".
        static func deletedWords(_ title: String, scope: SeriesScope) -> String {
            switch scope {
            case .single: "Deleted \(title)"
            case .future: "Deleted \(title) and the ones after it"
            case .all: "Deleted every \(title)"
            }
        }

        /// The note after a change past one occurrence.
        static func changedWords(_ scope: SeriesScope) -> String {
            scope == .all ? "Changed every repeat" : "Changed this one and the ones after it"
        }
    }

    /// The answers for this event, or nil when there is nothing to ask: it doesn't repeat, or only this occurrence can be reached
    /// (no connection yet, or an event read before its series was kept).
    func seriesQuestion(for event: CalendarEvent, deleting: Bool) -> SeriesQuestion? {
        guard event.isRecurring, let source else { return nil }
        let scopes = source.scopes(for: event)
        guard scopes.count > 1 else { return nil }
        return SeriesQuestion(deleting: deleting, scopes: scopes)
    }

    /// Delete from the form's button or the Delete key. An occurrence of a repeating event opens (or keeps) its form and asks
    /// which events; anything else is deleted at once, with Undo.
    func requestDelete(_ event: CalendarEvent) {
        guard canChange(event) else { return }
        guard let question = seriesQuestion(for: event, deleting: true) else {
            closeForm()
            delete(event)
            return
        }
        if form?.editing?.id != event.id {
            openEdit(event)
            guard form?.editing?.id == event.id else { return }
        }
        form?.asking = question
    }

    /// One of the form's answers to "which events?".
    func answer(_ scope: SeriesScope) async {
        guard let current = form, let question = current.asking else { return }
        if question.deleting {
            guard let event = current.editing else { return }
            closeForm()
            delete(event, scope: scope)
        } else {
            await save(scope: scope)
        }
    }

    /// Cancel on the question: back to the form as it was.
    func cancelQuestion() { form?.asking = nil }

    /// A change that reaches more than this occurrence. The loaded occurrences it reaches are drawn changed at once; Google is
    /// told; then a fetch brings the series as Google now has it. A failure puts them back and the form opens again. There is no
    /// Undo: the series has been rewritten (and for this and following, split in two), which can't be put back as it was.
    func writeSeriesChange(_ old: CalendarEvent, to draft: EventDraft, from form: Form, scope: SeriesScope, source: any CalendarSource) async {
        let before = events.filter { old.reaches($0, scope: scope) }
        var serials: [String: Int] = [:]
        instantly {
            for event in before {
                let changed = Self.applying(draft, from: old, to: event)
                replace(event.id, with: changed)
                serials[event.id] = hold(changed)
            }
            selected = events.first { $0.id == old.id }
        }
        writesInFlight += 1
        defer { writesInFlight -= 1 }
        do {
            _ = try await source.update(old, to: draft, scope: scope)
            toast(SeriesQuestion.changedWords(scope), nil, .seconds(4), nil)
            for (id, serial) in serials { clearHold(id, serial: serial) }
            await refresh()
        } catch {
            for (id, serial) in serials { clearHold(id, serial: serial) }
            for event in before { replace(event.id, with: event) }
            reopen(form, because: error, doing: "change")
        }
    }

    /// One occurrence as a change made on `old` leaves it: the same words, and its times moved by as much as `old`'s were. The
    /// occurrence that was changed takes the draft's times; one whose all day differs keeps its times until the fetch.
    nonisolated static func applying(_ draft: EventDraft, from old: CalendarEvent, to event: CalendarEvent) -> CalendarEvent {
        var changed = event
        changed.title = draft.title
        changed.location = draft.location.isEmpty ? nil : draft.location
        changed.notes = draft.notes.isEmpty ? nil : draft.notes
        changed.isFree = draft.showAsFree
        if event.id == old.id {
            changed.start = draft.start
            changed.end = draft.end
            changed.isAllDay = draft.isAllDay
        } else if draft.isAllDay == old.isAllDay, event.isAllDay == old.isAllDay {
            changed.start = event.start.addingTimeInterval(draft.start.timeIntervalSince(old.start))
            changed.end = changed.start.addingTimeInterval(draft.end.timeIntervalSince(draft.start))
        }
        return changed
    }
}
