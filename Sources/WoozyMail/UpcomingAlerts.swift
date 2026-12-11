// Event alerts and task reminders: which ones to set for the next 48 hours (UpcomingAlerts), the alert itself as Notification Center takes it, and the app model's side that keeps them in step with the calendar and Today.
import AppKit
import Foundation
import Observation
import UserNotifications
import WoozyMailCalendar
import WoozyMailCore

/// One alert set for later: an event about to start, or a task due now. Shown through the same notifier as new-mail banners.
struct ScheduledAlert: Equatable, Sendable {
    enum Target: Equatable, Sendable {
        /// The event's id ("calendarID/eventID") and its start, so a click that opens the app can still show the day.
        case event(id: String, start: Date)
        case task(id: Int)
    }

    var id: String
    var fireDate: Date
    var title: String
    var body: String
    var target: Target
    /// The call to join. Only an event alert carries it, and only then does the alert have a Join button.
    var joinURL: URL?
    /// The local time zone active when this alert was scheduled, so a time-zone change forces trigger re-registration.
    var timeZoneIdentifier: String = LocalTime.timeZone.identifier

    var isEvent: Bool { if case .event = target { true } else { false } }

    static let joinCategoryID = "event-join"
    static let joinAction = "join"

    /// The one button any alert carries. Tasks get none: a task is never ticked off from a banner.
    static func joinCategory() -> UNNotificationCategory {
        UNNotificationCategory(identifier: joinCategoryID,
                               actions: [UNNotificationAction(identifier: joinAction, title: "Join", options: [.foreground])],
                               intentIdentifiers: [])
    }

    var userInfo: [String: Any] {
        var info: [String: Any] = [:]
        switch target {
        case .event(let id, let start):
            info["kind"] = "event"; info["event"] = id; info["start"] = start.timeIntervalSince1970
            if let joinURL { info["join"] = joinURL.absoluteString }
        case .task(let id):
            info["kind"] = "task"; info["task"] = id
        }
        return info
    }

    /// What a clicked alert was for. Nil for a new-mail banner.
    static func target(from info: [AnyHashable: Any]) -> Target? {
        switch info["kind"] as? String {
        case "event":
            guard let id = info["event"] as? String, let start = info["start"] as? Double else { return nil }
            return .event(id: id, start: Date(timeIntervalSince1970: start))
        case "task":
            return (info["task"] as? Int).map { .task(id: $0) }
        default:
            return nil
        }
    }

    /// The call link a clicked Join carries, if it is still an https link.
    static func joinURL(from info: [AnyHashable: Any]) -> URL? {
        guard let text = info["join"] as? String, let url = URL(string: text), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }

    var categoryID: String { joinURL == nil ? "" : Self.joinCategoryID }

    /// The request as Notification Center takes it: a calendar trigger at the fire time, written out in Sydney time with its zone,
    /// so it goes off at the right moment whatever zone the Mac is set to.
    func request() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        content.categoryIdentifier = categoryID
        content.threadIdentifier = isEvent ? "events" : "tasks"
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: Self.components(fireDate), repeats: false))
    }

    static func components(_ date: Date) -> DateComponents {
        let calendar = LocalTime.calendar
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        parts.calendar = calendar
        parts.timeZone = LocalTime.timeZone
        return parts
    }
}

/// Settings for event alerts and task reminders. The lead wires them from Settings > General > Notifications.
struct AlertSettings: Equatable, Sendable {
    /// "Alerts for events": on by default.
    var eventAlerts = true
    /// "Alert before an event": minutes, for events that set no alert of their own.
    var eventMinutes = 10
    /// "Morning alert for all-day events": off by default.
    var allDayMorning = false
    /// The hour (Sydney) of that morning alert.
    var allDayHour = 8
    /// "Reminders for tasks due today": on by default.
    var taskReminders = true

    static let eventMinuteChoices = [5, 10, 15, 30]
}

/// Keeps the alerts set with the system in step with the calendar and Today: only for the next 48 hours, each set once, changed
/// when its event or task changes and taken back when it goes. An alert whose time has passed is forgotten, never taken back, so a
/// banner on show stays. Nothing here changes an event or a task.
@MainActor
final class UpcomingAlerts {
    var notifier: MailNotifying = NoNotifier()
    var settings = AlertSettings() { didSet { if settings != oldValue { changed() } } }
    /// Set by the app model: sets the alerts again after a settings change.
    var changed: () -> Void = {}
    static let window: TimeInterval = 48 * 60 * 60
    /// The system keeps only so many alerts waiting; the soonest are kept.
    static let cap = 60

    /// What is set with the system now, by id.
    private(set) var pending: [String: ScheduledAlert] = [:]
    private var systemPendingLoaded = false
    private var systemPendingTask: Task<Void, Never>?
    private var systemPending: Set<String> = []
    private var reconciledEvents = false
    private var reconciledTasks = false

    /// Reads pending event/task alerts left in Notification Center from prior launches once per launch so orphans can be removed.
    func startReconciliation() {
        guard !systemPendingLoaded, systemPendingTask == nil else { return }
        systemPendingTask = Task { @MainActor [weak self] in
            await self?.reconcileFromSystem()
        }
    }

    /// Loads pending alert identifiers from the notifier for one-time launch reconciliation.
    func reconcileFromSystem() async {
        guard !systemPendingLoaded else { return }
        let ids = await notifier.pendingIDs().filter { $0.hasPrefix("event:") || $0.hasPrefix("task:") }
        systemPending = Set(ids)
        systemPendingLoaded = true
        systemPendingTask = nil
        if !systemPending.isEmpty { changed() }
    }

    /// Sets what should be set and takes back what should not. `events` or `tasks` nil means "not known now" (the calendar has
    /// not loaded the next two days, the task list can't be read): the alerts of that kind already set are kept as they are.
    /// Returns what was set, for tests.
    @discardableResult
    func update(events: [CalendarEvent]?, tasks: [TodoItem]?, ticked: Set<Int> = [], quiet: QuietHours?, now: Date) -> [ScheduledAlert] {
        pending = pending.filter { $0.value.fireDate > now }
        let tz = LocalTime.timeZone.identifier
        let kept = pending.values.map { alert -> ScheduledAlert in
            var copy = alert
            copy.timeZoneIdentifier = tz
            return copy
        }
        let eventPart = settings.eventAlerts
            ? events.map { Self.eventAlerts($0, settings: settings, quiet: quiet, now: now) } ?? kept.filter(\.isEvent) : []
        let taskPart = settings.taskReminders
            ? tasks.map { Self.taskReminders($0, ticked: ticked, quiet: quiet, now: now) } ?? kept.filter { !$0.isEvent } : []

        var desired: [String: ScheduledAlert] = [:]
        for alert in (eventPart + taskPart).sorted(by: { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }).prefix(Self.cap) {
            if desired[alert.id] == nil { desired[alert.id] = alert }
        }
        var goneSet = Set(pending.keys.filter { desired[$0] == nil })
        if systemPendingLoaded {
            if !reconciledEvents, events != nil || !settings.eventAlerts {
                for id in systemPending where id.hasPrefix("event:") {
                    if desired[id] == nil { goneSet.insert(id) }
                }
                systemPending = systemPending.filter { !$0.hasPrefix("event:") }
                reconciledEvents = true
            }
            if !reconciledTasks, tasks != nil || !settings.taskReminders {
                for id in systemPending where id.hasPrefix("task:") {
                    if desired[id] == nil { goneSet.insert(id) }
                }
                systemPending = systemPending.filter { !$0.hasPrefix("task:") }
                reconciledTasks = true
            }
        }
        let gone = goneSet.sorted()
        if !gone.isEmpty { notifier.remove(ids: gone) }
        let set = desired.values.filter { pending[$0.id] != $0 }.sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
        for alert in set { notifier.schedule(alert) }
        pending = desired
        return set
    }

    /// An alert for each timed event in the next 48 hours that he hasn't declined, at its own alert time or the default; all-day
    /// events only when the morning alert is on, on their first day. None goes off in quiet hours.
    static func eventAlerts(_ events: [CalendarEvent], settings: AlertSettings, quiet: QuietHours?, now: Date) -> [ScheduledAlert] {
        events.compactMap { event in
            guard event.myResponse?.lowercased() != "declined" else { return nil }
            let fire: Date
            let lead: String
            if event.isAllDay {
                guard settings.allDayMorning,
                      let morning = LocalTime.calendar.date(bySettingHour: settings.allDayHour, minute: 0, second: 0, of: event.start) else { return nil }
                fire = morning
                lead = "Today"
            } else {
                let minutes = max(0, event.alertMinutes ?? settings.eventMinutes)
                fire = event.start.addingTimeInterval(-Double(minutes) * 60)
                lead = Self.lead(minutes)
            }
            guard fire > now, fire <= now.addingTimeInterval(window), quiet?.contains(fire) != true else { return nil }
            let place = event.location.flatMap { $0.contains("://") ? nil : $0 }
            let parts = [lead, place, event.meetingURL == nil ? nil : "Video call"].compactMap { $0 }
            return ScheduledAlert(id: "event:\(event.id)", fireDate: fire, title: event.title, body: parts.joined(separator: " · "),
                                  target: .event(id: event.id, start: event.start), joinURL: event.meetingURL)
        }
    }

    /// "In 10 min", "In 1 hr", "In 1 day".
    static func lead(_ minutes: Int) -> String {
        if minutes == 0 { return "Now" }
        if minutes % 1440 == 0 { return "In \(minutes / 1440) day" + (minutes == 1440 ? "" : "s") }
        if minutes % 60 == 0 { return "In \(minutes / 60) hr" }
        return "In \(minutes) min"
    }

    /// A reminder at the due time of each task in Today that has one, in the next 48 hours and outside quiet hours.
    static func taskReminders(_ tasks: [TodoItem], ticked: Set<Int>, quiet: QuietHours?, now: Date) -> [ScheduledAlert] {
        tasks.compactMap { task in
            guard !ticked.contains(task.id), let due = dueDate(task), due > now, due <= now.addingTimeInterval(window),
                  quiet?.contains(due) != true else { return nil }
            return ScheduledAlert(id: "task:\(task.id)", fireDate: due, title: task.title, body: "Due now", target: .task(id: task.id))
        }
    }

    /// The task's day and time as one moment in Sydney time. Nil without both.
    static func dueDate(_ task: TodoItem) -> Date? {
        guard let day = task.dueDate.flatMap(LocalTime.date(fromDay:)), let time = task.dueTime else { return nil }
        let bits = time.split(separator: ":").compactMap { Int($0) }
        guard bits.count >= 2, (0...23).contains(bits[0]), (0...59).contains(bits[1]) else { return nil }
        return LocalTime.calendar.date(bySettingHour: bits[0], minute: bits[1], second: 0, of: day)
    }
}

extension AppModel {
    /// Sets the alerts now and again whenever the events, Today's tasks, quiet hours or the minute change. Called once the
    /// notifier is in place; with `NoNotifier` it sets nothing anywhere.
    func watchAlerts() {
        alerts.changed = { [weak self] in self?.rescheduleAlerts() }
        alerts.startReconciliation()
        withObservationTracking { rescheduleAlerts() } onChange: { [weak self] in
            // Told before the change lands: the alerts are worked out again once it has.
            Task { @MainActor [weak self] in self?.watchAlerts() }
        }
    }

    /// Works out the alerts from what the calendar and Today hold now. The calendar counts when what it has loaded (or its
    /// rolling 48-hour cache) covers the next 48 hours; otherwise the event alerts already set stay.
    func rescheduleAlerts() {
        _ = calendar.minute
        let now = self.now
        let quiet = preferences.quietHours ? QuietHours(from: preferences.quietFrom, to: preferences.quietTo) : nil
        var events: [CalendarEvent]?
        if !calendarIsOn {
            events = []
        } else {
            events = calendar.upcomingVisible(now: now)
        }
        var items: [TodoItem]?
        if !tasks.isOn {
            items = []
        } else if tasks.status == .ready {
            items = tasks.items
        }
        let ticked = Set(tasks.items.filter(tasks.isTicked).map(\.id))
        alerts.update(events: events, tasks: items, ticked: ticked, quiet: quiet, now: now)
    }

    /// A click on an event alert opens the calendar on that event; on a task reminder, the tasks.
    func openFromAlert(_ target: ScheduledAlert.Target) {
        newMail.bringForward()
        switch target {
        case .event(let id, let start):
            guard calendarIsOn else { return show(.mail) }
            if calendar.events.contains(where: { $0.id == id }) {
                openEvent(id)
            } else {
                show(.calendar)
                calendar.show(start)
            }
        case .task:
            show(tasksIsOn ? .tasks : .home)
        }
    }
}
