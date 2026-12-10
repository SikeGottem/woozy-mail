// The event form opened from a quick-add line or as a duplicate of an event: filled in, shown for a look, and written only on Add.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

extension CalendarModel {
    /// What a quick-add line would open, read now: the title, the days and times, and the repeat.
    func quickAddEvent(_ text: String) -> QuickAdd.Event {
        QuickAdd.parse(text, now: now).resolve(now: now, fallbackDay: focusDay, startOn: { self.defaultStart(on: $0) }, length: newEventLength)
    }

    /// A quick-add line: the form for a new event opens filled in from it, for a look before Add. Nothing is written until then.
    /// False when the line is empty, or a form with typing in it is in the way (it shakes).
    @discardableResult
    func quickAdd(_ text: String) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if let form, form.isDirty { refuse(); return false }
        let event = quickAddEvent(text)
        openNew(prefilling: Prefill(title: event.title, start: event.start, end: event.end, isAllDay: event.isAllDay,
                                    repeatRule: event.repeatRule))
        return form != nil
    }

    /// Duplicate: the form for a new event, filled in with this one's title, day, times, place, notes and free or busy, in its
    /// own calendar when that can be written to. Same day, same time: the plainest copy, moved in the form if wanted. Guests,
    /// a call and the repeat are never copied, and nothing is written until Add.
    func duplicate(_ event: CalendarEvent) {
        // An all-day event ends at the midnight after its last day; the form holds the last day itself.
        let end = event.isAllDay ? (LocalTime.calendar.date(byAdding: .day, value: -1, to: event.end) ?? event.end) : event.end
        openNew(prefilling: Prefill(title: event.title, start: event.start, end: max(end, event.start), isAllDay: event.isAllDay,
                                    location: event.location ?? "", notes: event.notes ?? "", accountEmail: event.accountEmail,
                                    calendarID: event.calendarID, showAsFree: event.isFree))
    }
}
