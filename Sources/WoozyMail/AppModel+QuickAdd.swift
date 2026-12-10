// Quick add and Duplicate from either side of the app: the calendar toolbar's line and the command bar's "New event: …" open a filled-in form; ⌘D copies the open event into one.
import Foundation
import WoozyMailCalendar

extension AppModel {
    /// A quick-add line, from the calendar's toolbar or the command bar: the calendar comes forward with the new event's form
    /// filled in from it. Nothing is written until Add.
    @discardableResult
    func quickAdd(_ text: String) -> Bool {
        guard calendarIsOn else { return false }
        show(.calendar)
        commandOpen = false
        return calendar.quickAdd(text)
    }

    /// "New event: lunch with Sam", with what it reads as beside it ("Fri 12 Dec, 1 to 2 pm"), when the bar's words name a
    /// day, a time, a length or a repeat and leave a title. Read again when it runs, so it is never stale.
    var quickAddCommandItem: CommandItem? {
        let query = commandQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard calendarIsOn, !query.isEmpty else { return nil }
        let parsed = QuickAdd.parse(query, now: now)
        guard parsed.saysWhen, !parsed.title.isEmpty else { return nil }
        let event = calendar.quickAddEvent(query)
        return CommandItem(id: "quick-add", label: "New event: \(event.title)", hint: QuickAdd.words(event, now: now),
                           action: .quickAdd(query), search: query)
    }

    /// ⌘D on the calendar: the open event (its form, or its card) is copied into a new event's form. False with none open.
    func duplicateOpenEvent() -> Bool {
        guard let event = calendar.form?.editing ?? calendar.selected else { return false }
        // A form with typing in it stays, and shakes.
        if calendar.formDirty { calendar.refuse(); return true }
        calendar.duplicate(event)
        return true
    }
}
