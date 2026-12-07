// Fixture state.json in the engine's schema, relative to a given time, for --snapshot renders and unit tests only.
import Foundation

public enum SamplePlan {
    public struct Options: Sendable {
        public var ageMinutes: Double = 0
        public var calendarKnown = true
        public var calendarStale = false
        public var inEvent = false
        public var eventSoon = false
        public var freeNow = true
        public var todayTaskIDs: [Int64] = []
        public var pickTaskIDs: [Int64] = []
        public var missedTaskID: Int64? = nil
        public var conflictTaskID: Int64? = nil
        public var looksDoneTaskID: Int64? = nil
        public var confirmationSummaries: [String] = []
        public var unverifiedCalendars: [String] = []
        /// Deadlines overdue by this many days each, oldest first.
        public var overdueDeadlineDays: [Int] = []
        /// (kind, refs): extra conflicts, for the amber card's rules.
        public var extraConflicts: [(kind: String, text: String, refs: [String])] = []
        /// A plain overlap today, so its card counts as needing him now.
        public var doubleBookedToday = false
        public var pickEstimate: Int? = nil
        public var bookedTaskID: Int64? = nil
        public var freeWeekHours: Double = 0
        /// All-day, runs through two days from now, and is what's happening now: the Away at conference shape.
        public var allDayNow = false
        /// Replaces the free-marked row with the real director-interviews shape: all-day, began two days ago, last day today.
        public var allDayAlsoOn = false
        /// Open GitHub issues the plan lists.
        public var issueTitles: [String] = []
        /// The "intake" object, verbatim. With none, a run that finished clean just now.
        public var intakeJSON: String? = nil
        /// A state file from an engine older than the intake report.
        public var intakeMissing = false
        /// The order the engine puts the Today and Later lanes in.
        public var todayLane: [Int64] = []
        public var laterLane: [Int64] = []
        public init() {}
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TodoDatabase.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    public static func json(now: Date, _ options: Options = .init()) -> Data {
        let generated = now.addingTimeInterval(-options.ageMinutes * 60)
        let soonStart = now.addingTimeInterval(options.eventSoon ? 12 * 60 : 100 * 60)
        let event = { (id: String, title: String, start: Date, end: Date) -> [String: Any] in
            ["id": id, "title": title, "start": iso(start), "end": iso(end), "all_day": false, "busy": true]
        }
        let current: Any = options.inEvent
            ? event("studio-now", "Studio", now.addingTimeInterval(-40 * 60), now.addingTimeInterval(80 * 60)) : NSNull()
        let next = event("studio", "Studio", soonStart, soonStart.addingTimeInterval(120 * 60))
        let allDay: Any = ["id": "away", "title": "Away at conference", "start": dayString(now, offset: -2), "end": dayString(now, offset: 2), "all_day": true, "busy": true]
        let alsoOn: [String: Any] = options.allDayAlsoOn
            ? ["title": "director interviews", "start": dayString(now, offset: -2), "end": dayString(now, offset: 1), "all_day": true, "why_not_busy": "marked free"]
            : ["title": "Flight to Melbourne", "start": iso(now.addingTimeInterval(50 * 60))]
        let laneRow = { (id: Int64) -> [String: Any] in ["kind": "task", "id": id, "title": "Task \(id)", "status": "todo"] }
        let picks: [[String: Any]] = options.pickTaskIDs.map { id in
            ["kind": "task", "id": id, "title": "Pick \(id)", "status": "todo", "priority": "high",
             "due_date": NSNull(), "dependents_open": 1, "project": "Acme", "estimated_minutes": options.pickEstimate.map { $0 as Any } ?? NSNull()]
        } + [["kind": "deadline", "id": 77, "title": "MKTG1100 essay", "due_date": dayString(now, offset: 5), "weight": 40.0]]
        var missed: [[String: Any]] = []
        if let id = options.missedTaskID {
            missed.append(["event_id": "block-1", "calendar_id": "cal-1", "minutes": 60, "task_id": id, "task_title": "Acme invoice",
                           "start": iso(now.addingTimeInterval(-3 * 3600)), "end": iso(now.addingTimeInterval(-2 * 3600)),
                           "has_later_block": false, "stale": false])
        }
        var conflicts: [[String: Any]] = []
        if let id = options.conflictTaskID {
            conflicts.append(["kind": "blocked_due_soon", "text": "Acme invoice is due in 2 days but blocked: waiting on Jordan.",
                              "refs": ["task:\(id)"], "stale": false])
        }
        for extra in options.extraConflicts {
            conflicts.append(["kind": extra.kind, "text": extra.text, "refs": extra.refs, "stale": false])
        }
        if options.doubleBookedToday {
            conflicts.append(["kind": "double_booked", "text": "Studio and Dentist overlap today.", "refs": ["event:studio", "event:dentist"], "stale": false])
        }
        let overdueDeadlines: [[String: Any]] = options.overdueDeadlineDays.enumerated().map { index, days in
            ["kind": "deadline", "id": 100 + index, "title": "Old deadline \(index + 1)", "status": "upcoming", "due_date": dayString(now, offset: -days)]
        }
        for row in overdueDeadlines {
            conflicts.append(["kind": "stale_deadline", "text": "\(row["title"] ?? "") is overdue. Confirm what happened.", "refs": ["deadline:\(row["id"] ?? "")"], "stale": false])
        }
        var eventsToday: [[String: Any]] = [next]
        if options.doubleBookedToday { eventsToday.append(event("dentist", "Dentist", soonStart, soonStart.addingTimeInterval(1800))) }
        if let id = options.bookedTaskID {
            var block = event("block-later", "Booked", soonStart.addingTimeInterval(4 * 3600), soonStart.addingTimeInterval(5 * 3600))
            block["tagged"] = true
            block["task_id"] = id
            eventsToday.append(block)
        }
        var looksDone: [[String: Any]] = []
        if let id = options.looksDoneTaskID {
            looksDone.append(["task_id": id, "title": "Looks done task", "evidence": "All 3 of its subtasks are done."])
        }
        var root: [String: Any] = [
            "schema_version": 1,
            "generated_at": iso(generated),
            "timezone": "Australia/Sydney",
            "calendar_known": options.calendarKnown,
            "unverified_calendars": options.unverifiedCalendars,
            "pending_confirmations": options.confirmationSummaries.enumerated().map { index, summary in
                ["id": "cfm_sample\(index)", "summary": summary, "tool": "complete_task", "expires_at": iso(now.addingTimeInterval(3600))] as [String: Any]
            },
            "stale_sources": options.calendarStale ? ["calendar"] : [String](),
            "sources": ["calendar": ["verified_at": iso(now.addingTimeInterval(options.calendarStale ? -3 * 3600 : -60)),
                                     "stale": options.calendarStale, "error": NSNull()]],
            "next_up": [
                "current_event": options.allDayNow ? allDay : current,
                "next_event": next,
                "free_now": options.calendarKnown ? (options.freeNow && !options.inEvent && !options.allDayNow) : NSNull(),
                "free_until": options.freeNow && !options.inEvent && !options.allDayNow ? iso(soonStart) : NSNull(),
                "item": options.pickTaskIDs.first.map { ["kind": "task", "id": $0, "title": "Pick \($0)", "status": "todo"] as [String: Any] } ?? NSNull(),
                "calendar_stale": options.calendarStale,
            ] as [String: Any],
            "today_picks": picks,
            "due_soon": [["kind": "deadline", "id": 77, "title": "MKTG1100 essay", "due_date": dayString(now, offset: 5), "weight": 40.0]],
            "overdue": overdueDeadlines,
            "free_today": ["known": true, "blocks": [[
                "start": iso(now), "end": iso(soonStart),
                "overlaps_free_marked": [alsoOn],
            ]]],
            "free_week": ["known": options.freeWeekHours > 0, "days": options.freeWeekHours > 0 ? [[
                "blocks": [["start": iso(now.addingTimeInterval(24 * 3600)), "end": iso(now.addingTimeInterval(24 * 3600 + options.freeWeekHours * 3600)), "overlaps_free_marked": [[String: Any]]()]],
            ]] : [[String: Any]]()],
            "events_today": eventsToday,
            "events_week": [[String: Any]](),
            "config": ["overdue_grace_days": 14],
            "conflicts": conflicts,
            "missed_blocks": missed,
            "looks_done": looksDone,
        ]
        root["repo_issues"] = options.issueTitles.enumerated().map { index, title in
            ["repository": "tidepool", "number": 30 + index, "title": title, "url": "https://github.com/woozy-example/tidepool/issues/\(30 + index)"] as [String: Any]
        }
        if let intake = options.intakeJSON, let object = try? JSONSerialization.jsonObject(with: Data(intake.utf8)) {
            root["intake"] = object
        } else if !options.intakeMissing {
            root["intake"] = ["last_run": iso(generated), "last_ok": iso(generated), "ok": true] as [String: Any]
        }
        if !options.todayLane.isEmpty || !options.laterLane.isEmpty {
            root["lanes"] = ["today": options.todayLane.map(laneRow), "waiting": [[String: Any]](), "later": options.laterLane.map(laneRow)]
        }
        return (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data()
    }

    private static func dayString(_ now: Date, offset: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        let day = calendar.date(byAdding: .day, value: offset, to: now) ?? now
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TodoDatabase.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: day)
    }
}
