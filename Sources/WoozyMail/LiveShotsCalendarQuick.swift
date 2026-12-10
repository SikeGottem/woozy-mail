// Live pictures of the calendar's quick add (the toolbar line, the form it opens, the command bar's "New event: …") and of the "which events?" answers for a repeating event.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

@MainActor
func calendarQuickStageCases() -> [StageCase] {
    /// The next Gym this week, one of the sample's repeating events.
    func gym(_ model: AppModel) -> CalendarEvent? {
        model.calendar.events.first { $0.title == "Gym" && $0.isRecurring && $0.end > model.now }
    }
    return [
        StageCase(name: "calendar-quick-add", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.quickAddText = "lunch with Sam fri 1pm"
        },
        StageCase(name: "calendar-quick-add-form", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.quickAdd("standup weekdays 9am")
        },
        StageCase(name: "calendar-quick-add-command", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.openCommandBar()
            model.commandQuery = "dentist tomorrow 3:30-4:15"
        },
        StageCase(name: "calendar-series-change", liveOnly: true) { model, _ in
            model.show(.calendar)
            guard let gym = gym(model) else { return }
            model.calendar.show(gym.start)
            model.calendar.openEdit(gym)
            model.calendar.form?.title = "Gym with Marek"
            await model.calendar.save()
        },
        StageCase(name: "calendar-series-delete", liveOnly: true) { model, _ in
            model.show(.calendar)
            guard let gym = gym(model) else { return }
            model.calendar.show(gym.start)
            model.calendar.requestDelete(gym)
        },
    ]
}
