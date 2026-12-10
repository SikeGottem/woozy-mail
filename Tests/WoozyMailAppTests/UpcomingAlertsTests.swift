// Tests event alerts and task reminders with the fake notifier: what is set and when, replaced on a change, taken back when gone, declined and all-day events, the 48-hour window, quiet hours, Join only with a call, reminders only with a due time, the watch following calendar changes, and a click opening the right side.
import Foundation
import Testing
import UserNotifications
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

/// 2:10 pm in Sydney on a Thursday.
private let now = snapshotNow

private func at(hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }

private func event(_ id: String, _ title: String = "Studio sync", start: Date = at(hours: 2), allDay: Bool = false, place: String? = nil,
                   call: URL? = nil, response: String? = nil, alert: Int? = nil) -> CalendarEvent {
    CalendarEvent(id: "cal/\(id)", eventID: id, calendarID: "cal", accountEmail: "me@example.com", title: title, start: start,
                  end: start.addingTimeInterval(allDay ? 86400 : 3600), isAllDay: allDay, location: place, myResponse: response,
                  meetingURL: call, alertMinutes: alert)
}

private let call = URL(string: "https://meet.example.com/abc-defg")!

@MainActor
private func makeAlerts(_ settings: AlertSettings = AlertSettings()) -> (UpcomingAlerts, FakeNotifier) {
    let fake = FakeNotifier()
    let alerts = UpcomingAlerts()
    alerts.notifier = fake
    alerts.settings = settings
    return (alerts, fake)
}

@MainActor
@Suite struct EventAlerts {
    @Test func anEventGetsAnAlertTenMinutesBeforeWithItsPlace() throws {
        let (alerts, fake) = makeAlerts()
        alerts.update(events: [event("a", place: "Room 4")], tasks: [], quiet: nil, now: now)
        let alert = try #require(fake.scheduled.first)
        #expect(fake.scheduled.count == 1)
        #expect(alert.title == "Studio sync" && alert.body == "In 10 min · Room 4")
        #expect(alert.fireDate == at(hours: 2).addingTimeInterval(-600))
        #expect(alert.target == .event(id: "cal/a", start: at(hours: 2)))
    }

    @Test func theEventsOwnAlertWinsOverTheDefault() {
        let (alerts, fake) = makeAlerts(AlertSettings(eventMinutes: 15))
        alerts.update(events: [event("a", alert: 30), event("b", start: at(hours: 3))], tasks: [], quiet: nil, now: now)
        #expect(fake.scheduled.map(\.body) == ["In 30 min", "In 15 min"])
        #expect(UpcomingAlerts.lead(60) == "In 1 hr" && UpcomingAlerts.lead(1440) == "In 1 day")
    }

    @Test func joinOnlyWithACallLink() throws {
        let (alerts, fake) = makeAlerts()
        alerts.update(events: [event("a", place: "https://meet.example.com/abc-defg", call: call), event("b", start: at(hours: 4))],
                      tasks: [], quiet: nil, now: now)
        let withCall = try #require(fake.scheduled.first { $0.id == "event:cal/a" })
        let without = try #require(fake.scheduled.first { $0.id == "event:cal/b" })
        #expect(withCall.body == "In 10 min · Video call", "a link as the place is not named as a place")
        #expect(withCall.categoryID == ScheduledAlert.joinCategoryID && withCall.joinURL == call)
        #expect(without.categoryID.isEmpty && without.joinURL == nil)
        #expect(ScheduledAlert.joinURL(from: withCall.userInfo) == call)
        #expect(ScheduledAlert.target(from: withCall.userInfo) == withCall.target)
        // The one category has Join and nothing else.
        #expect(ScheduledAlert.joinCategory().actions.map(\.title) == ["Join"])
        #expect(ScheduledAlert.joinURL(from: ["join": "http://meet.example.com/x"]) == nil, "only https")
    }

    @Test func theRequestCarriesItsMomentWithSydneysZone() throws {
        let alert = ScheduledAlert(id: "event:x", fireDate: at(hours: 2), title: "T", body: "B", target: .event(id: "x", start: at(hours: 2)))
        let trigger = try #require(alert.request().trigger as? UNCalendarNotificationTrigger)
        #expect(!trigger.repeats)
        #expect(trigger.dateComponents.calendar?.date(from: trigger.dateComponents) == at(hours: 2))
    }

    @Test func declinedEventsAreSkipped() {
        let (alerts, fake) = makeAlerts()
        alerts.update(events: [event("a", response: "declined"), event("b", response: "accepted")], tasks: [], quiet: nil, now: now)
        #expect(fake.scheduled.map(\.id) == ["event:cal/b"])
    }

    @Test func onlyTheNext48Hours() {
        let (alerts, fake) = makeAlerts()
        alerts.update(events: [event("past", start: at(hours: -1)), event("soon", start: at(hours: 0.1)), event("in", start: at(hours: 47)),
                               event("far", start: at(hours: 49))], tasks: [], quiet: nil, now: now)
        // "soon" starts in six minutes: its ten-minute alert time has gone.
        #expect(fake.scheduled.map(\.id) == ["event:cal/in"])
    }

    @Test func allDayEventsOnlyWithTheMorningAlert() {
        let tomorrow = LocalTime.calendar.date(byAdding: .day, value: 1, to: LocalTime.calendar.startOfDay(for: now))!
        let holiday = event("h", "Studio closed", start: tomorrow, allDay: true)
        let (off, offFake) = makeAlerts()
        off.update(events: [holiday], tasks: [], quiet: nil, now: now)
        #expect(offFake.scheduled.isEmpty)

        let (on, onFake) = makeAlerts(AlertSettings(allDayMorning: true, allDayHour: 8))
        on.update(events: [holiday], tasks: [], quiet: nil, now: now)
        #expect(onFake.scheduled.first?.fireDate == LocalTime.calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow))
        #expect(onFake.scheduled.first?.body == "Today")
    }

    @Test func aChangeReplacesTheAlertAndAGoneEventIsTakenBack() {
        let (alerts, fake) = makeAlerts()
        alerts.update(events: [event("a"), event("b", start: at(hours: 5))], tasks: [], quiet: nil, now: now)
        #expect(fake.scheduled.count == 2)

        // The same again sets nothing new.
        alerts.update(events: [event("a"), event("b", start: at(hours: 5))], tasks: [], quiet: nil, now: now)
        #expect(fake.scheduled.count == 2 && fake.removed.isEmpty)

        // a moved an hour later; b deleted.
        alerts.update(events: [event("a", start: at(hours: 3))], tasks: [], quiet: nil, now: now)
        #expect(fake.removed == ["event:cal/b"])
        #expect(fake.scheduled.last?.id == "event:cal/a" && fake.scheduled.last?.fireDate == at(hours: 3).addingTimeInterval(-600))
        #expect(alerts.pending.keys.sorted() == ["event:cal/a"])
    }

    @Test func anAlertThatHasGoneOffIsForgottenNotTakenBack() {
        let (alerts, fake) = makeAlerts()
        alerts.update(events: [event("a")], tasks: [], quiet: nil, now: now)
        // Past its time, the event is gone from the list: the banner on show stays.
        alerts.update(events: [], tasks: [], quiet: nil, now: at(hours: 2))
        #expect(fake.removed.isEmpty && alerts.pending.isEmpty)
    }

    @Test func eventsNotKnownKeepWhatIsSet() {
        let (alerts, fake) = makeAlerts()
        alerts.update(events: [event("a")], tasks: [], quiet: nil, now: now)
        alerts.update(events: nil, tasks: [], quiet: nil, now: now)
        #expect(fake.removed.isEmpty && alerts.pending.keys.sorted() == ["event:cal/a"])
    }

    @Test func quietHoursSetNothingInThem() {
        let (alerts, fake) = makeAlerts()
        let night = LocalTime.calendar.date(bySettingHour: 23, minute: 0, second: 0, of: now)!
        let morning = LocalTime.calendar.date(byAdding: .hour, value: 10, to: night)!
        alerts.update(events: [event("late", start: night), event("nine", start: morning)], tasks: [], quiet: QuietHours(from: 22, to: 7), now: now)
        #expect(fake.scheduled.map(\.id) == ["event:cal/nine"])
    }

    @Test func turningEventAlertsOffTakesThemBack() {
        let (alerts, fake) = makeAlerts()
        var asked = 0
        alerts.changed = { asked += 1 }
        alerts.update(events: [event("a")], tasks: [], quiet: nil, now: now)
        alerts.settings.eventAlerts = false
        #expect(asked == 1)
        alerts.update(events: [event("a")], tasks: [], quiet: nil, now: now)
        #expect(fake.removed == ["event:cal/a"])
    }
}

@MainActor
@Suite struct TaskReminders {
    private var day: String { LocalTime.dayString(now) }

    @Test func onlyATaskWithADueTimeGetsAReminder() throws {
        let (alerts, fake) = makeAlerts()
        let tasks = [TodoItem(id: 1, title: "Send the proofs", dueDate: day, dueTime: "17:00"),
                     TodoItem(id: 2, title: "Tidy the folder", dueDate: day),
                     TodoItem(id: 3, title: "Call the printer")]
        alerts.update(events: [], tasks: tasks, quiet: nil, now: now)
        let reminder = try #require(fake.scheduled.first)
        #expect(fake.scheduled.count == 1)
        #expect(reminder.title == "Send the proofs" && reminder.body == "Due now" && reminder.target == .task(id: 1))
        #expect(reminder.fireDate == LocalTime.calendar.date(bySettingHour: 17, minute: 0, second: 0, of: now))
        // No button on a task: it is never ticked off from a banner.
        #expect(reminder.categoryID.isEmpty && reminder.joinURL == nil)
    }

    @Test func pastTickedQuietAndOffAreLeftOut() {
        let tasks = [TodoItem(id: 1, title: "Earlier", dueDate: day, dueTime: "09:00"),
                     TodoItem(id: 2, title: "Ticked", dueDate: day, dueTime: "18:00"),
                     TodoItem(id: 3, title: "Late", dueDate: day, dueTime: "23:30"),
                     TodoItem(id: 4, title: "Fine", dueDate: day, dueTime: "16:00")]
        let (alerts, fake) = makeAlerts()
        alerts.update(events: [], tasks: tasks, ticked: [2], quiet: QuietHours(from: 22, to: 7), now: now)
        #expect(fake.scheduled.map(\.title) == ["Fine"])

        let (off, offFake) = makeAlerts(AlertSettings(taskReminders: false))
        off.update(events: [], tasks: tasks, quiet: nil, now: now)
        #expect(offFake.scheduled.isEmpty)
    }

    @Test func aNewDueTimeReplacesTheReminder() {
        let (alerts, fake) = makeAlerts()
        alerts.update(events: [], tasks: [TodoItem(id: 1, title: "Proofs", dueDate: day, dueTime: "17:00")], quiet: nil, now: now)
        alerts.update(events: [], tasks: [TodoItem(id: 1, title: "Proofs", dueDate: day, dueTime: "18:00")], quiet: nil, now: now)
        #expect(fake.scheduled.map(\.id) == ["task:1", "task:1"])
        alerts.update(events: [], tasks: [], quiet: nil, now: now)
        #expect(fake.removed == ["task:1"])
    }
}

/// A calendar with the given events and nothing else.
private struct FixedCalendar: CalendarSource {
    var events: [CalendarEvent]
    func calendars() async throws -> [CalendarInfo] { [CalendarInfo(id: "cal", accountEmail: "me@example.com", title: "Work", isPrimary: true)] }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        events.filter { $0.end > from && $0.start < to }
    }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { throw MailError("no") }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { throw MailError("no") }
    func delete(_ event: CalendarEvent) async throws { throw MailError("no") }
}

/// A calendar whose events can change between fetches.
private final class ChangingCalendar: CalendarSource, @unchecked Sendable {
    private let lock = NSLock()
    private var held: [CalendarEvent]
    init(_ events: [CalendarEvent]) { held = events }
    func set(_ events: [CalendarEvent]) { lock.withLock { held = events } }
    func calendars() async throws -> [CalendarInfo] { [CalendarInfo(id: "cal", accountEmail: "me@example.com", title: "Work", isPrimary: true)] }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        lock.withLock { held }.filter { $0.end > from && $0.start < to }
    }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { throw MailError("no") }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { throw MailError("no") }
    func delete(_ event: CalendarEvent) async throws { throw MailError("no") }
}

/// Today with fixed tasks: no file is read.
private struct FixedTasks: TaskListSource {
    var tasks: [TodoItem]
    func today() async throws -> TodoDay { TodoDay(tasks: tasks, asOf: now) }
    func complete(id: Int) async throws -> String? { Issue.record("a reminder never completes a task"); return nil }
    func add(title: String) async throws -> CreatedTask { throw MailError("no") }
    func undo(changeID: String) async throws {}
}

@MainActor
@Suite struct AlertsInTheApp {
    @Test func theAppSetsAlertsFromItsCalendarAndTodayAndAClickOpensTheRightSide() async throws {
        let calendar = CalendarModel(source: FixedCalendar(events: [event("a", call: call)]), clock: { now })
        let tasks = TasksModel(source: FixedTasks(tasks: [TodoItem(id: 7, title: "Send the proofs", dueDate: LocalTime.dayString(now), dueTime: "17:00")]),
                               clock: { now })
        let model = AppModel(service: SampleMailService(now: now, draftDelay: .zero), calendar: calendar, tasks: tasks, clock: { now })
        await calendar.refresh()
        await tasks.refresh()
        let fake = FakeNotifier()
        model.alerts.notifier = fake
        model.rescheduleAlerts()
        #expect(fake.scheduled.map(\.id).sorted() == ["event:cal/a", "task:7"])

        model.openFromAlert(.event(id: "cal/a", start: at(hours: 2)))
        #expect(model.mode == .calendar)
        model.openFromAlert(.task(id: 7))
        #expect(model.mode == .tasks || model.mode == .home)
    }

    @Test func theWatchSetsAlertsAgainWhenTheCalendarChanges() async throws {
        let source = ChangingCalendar([event("a"), event("b", start: at(hours: 5))])
        let calendar = CalendarModel(source: source, clock: { now })
        let model = AppModel(service: SampleMailService(now: now, draftDelay: .zero), calendar: calendar, clock: { now })
        await calendar.refresh()
        let fake = FakeNotifier()
        model.alerts.notifier = fake
        model.watchAlerts()
        #expect(fake.scheduled.map(\.id).sorted() == ["event:cal/a", "event:cal/b"])

        // b is deleted elsewhere: the next fetch takes its alert back.
        source.set([event("a")])
        await calendar.refresh()
        for _ in 0..<20 where fake.removed.isEmpty { await Task.yield() }
        #expect(fake.removed == ["event:cal/b"])

        // a moves: the watch was set again, so its alert moves too.
        source.set([event("a", start: at(hours: 6))])
        await calendar.refresh()
        for _ in 0..<20 where fake.scheduled.count < 3 { await Task.yield() }
        #expect(fake.scheduled.last?.fireDate == at(hours: 6).addingTimeInterval(-600))
    }
}
