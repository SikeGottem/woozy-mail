// The engine's state.json as tolerant Codable types, plus the PlanSource and PlanActions seams the panel reads through.
import Foundation

public struct PlanSourceStatus: Decodable, Equatable, Sendable {
    public var verifiedAt: Date?
    public var stale: Bool
    /// The optional tool behind this source was never installed. That isn't a failure, so it never reads as one.
    public var notConnected: Bool

    enum CodingKeys: String, CodingKey { case verifiedAt = "verified_at", stale, status, notConnected = "not_connected" }

    public init(verifiedAt: Date? = nil, stale: Bool = false, notConnected: Bool = false) {
        self.verifiedAt = verifiedAt
        self.stale = stale
        self.notConnected = notConnected
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        verifiedAt = c.lenient(String.self, .verifiedAt).flatMap(PlanTime.parse)
        stale = c.lenient(Bool.self, .stale) ?? false
        notConnected = (c.lenient(Bool.self, .notConnected) ?? false) || c.lenient(String.self, .status) == notConnectedStatus
    }
}

/// The engine's word for an optional tool that was never installed.
let notConnectedStatus = "not_connected"

public struct PlanEvent: Decodable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var allDay: Bool
    public var tagged: Bool
    public var taskID: Int64?
    /// The one id a write can name. State files from before the engine wrote it have none, and then nothing is offered.
    public var calendarID: String?
    /// Marked TBC or tentative. It still takes the time, but its end is part of what nobody has settled, so that's never printed.
    public var timeUnconfirmed: Bool

    enum CodingKeys: String, CodingKey { case id, title, start, end, tagged, allDay = "all_day", taskID = "task_id", calendarID = "calendar_id", timeUnconfirmed = "time_unconfirmed" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawStart = c.lenient(String.self, .start)
        guard let start = rawStart.flatMap(PlanTime.parse),
              let end = c.lenient(String.self, .end).flatMap(PlanTime.parse) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "event without times"))
        }
        self.start = start
        self.end = end
        id = c.lenient(String.self, .id) ?? ""
        title = c.lenient(String.self, .title) ?? ""
        // A file that doesn't say still gives it away: an all-day row's times are bare dates.
        allDay = c.lenient(Bool.self, .allDay) ?? rawStart.map(TodoDatabase.isISODate) ?? false
        tagged = c.lenient(Bool.self, .tagged) ?? false
        taskID = c.lenient(Int64.self, .taskID)
        calendarID = c.lenient(String.self, .calendarID).flatMap { $0.isEmpty ? nil : $0 }
        timeUnconfirmed = c.lenient(Bool.self, .timeUnconfirmed) ?? false
    }
}

public struct PlanItem: Decodable, Equatable, Sendable {
    public var kind: String
    public var id: Int64
    public var title: String
    public var status: String?
    public var priority: String?
    public var dueDate: String?
    public var dueTime: String?
    public var minutesLate: Int?
    public var estimatedMinutes: Int?
    /// When the engine last saw this task change. Absent from older state files.
    public var lastTouched: Date?
    /// Sydney calendar days since then, by the engine's count, which is the one every surface should agree on.
    public var untouchedDays: Int?
    public var project: String?
    public var dependentsOpen: Int
    public var weight: Double?

    enum CodingKeys: String, CodingKey {
        case kind, id, title, status, priority, project, weight
        case dueDate = "due_date", dueTime = "due_time", minutesLate = "minutes_late", estimatedMinutes = "estimated_minutes"
        case lastTouched = "last_touched", untouchedDays = "untouched_days", dependentsOpen = "dependents_open"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        guard kind == "task" || kind == "deadline" else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown kind"))
        }
        id = try c.decode(Int64.self, forKey: .id)
        title = c.lenient(String.self, .title) ?? ""
        status = c.lenient(String.self, .status)
        priority = c.lenient(String.self, .priority)
        dueDate = c.lenient(String.self, .dueDate)
        dueTime = c.lenient(String.self, .dueTime)
        minutesLate = c.lenient(Int.self, .minutesLate)
        estimatedMinutes = c.lenient(Int.self, .estimatedMinutes)
        lastTouched = c.lenient(String.self, .lastTouched).flatMap(PlanTime.parse)
        untouchedDays = c.lenient(Int.self, .untouchedDays)
        project = c.lenient(String.self, .project)
        dependentsOpen = c.lenient(Int.self, .dependentsOpen) ?? 0
        weight = c.lenient(Double.self, .weight)
    }

    public var key: String { "\(kind):\(id)" }
}

public struct PlanNextUp: Decodable, Equatable, Sendable {
    public var currentEvent: PlanEvent?
    public var nextEvent: PlanEvent?
    public var freeNow: Bool?
    public var freeUntil: Date?
    /// "Free until about 6 pm; Basketball time is TBC": what the header says in place of "Free until" when the next event isn't settled.
    public var freeNote: String?
    public var item: PlanItem?
    public var calendarStale: Bool

    enum CodingKeys: String, CodingKey {
        case item
        case currentEvent = "current_event", nextEvent = "next_event", freeNow = "free_now", freeUntil = "free_until", freeNote = "free_note"
        case calendarStale = "calendar_stale"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currentEvent = c.lenient(PlanEvent.self, .currentEvent)
        nextEvent = c.lenient(PlanEvent.self, .nextEvent)
        freeNow = c.lenient(Bool.self, .freeNow)
        freeUntil = c.lenient(String.self, .freeUntil).flatMap(PlanTime.parse)
        freeNote = c.lenient(String.self, .freeNote).flatMap { $0.isEmpty ? nil : $0 }
        item = c.lenient(PlanItem.self, .item)
        calendarStale = c.lenient(Bool.self, .calendarStale) ?? false
    }
}

public struct PlanFreeMarked: Decodable, Equatable, Sendable {
    public var title: String
    public var start: Date?
    /// Exclusive on an all-day row, as the engine writes it.
    public var end: Date?
    public var allDay: Bool
    public var whyNotBusy: String?

    /// The engine's reason for a tagged block whose task is closed.
    public static let finishedBlockReason = "block for a finished task"

    enum CodingKeys: String, CodingKey { case title, start, end, allDay = "all_day", whyNotBusy = "why_not_busy" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.lenient(String.self, .title) ?? ""
        let rawStart = c.lenient(String.self, .start)
        start = rawStart.flatMap(PlanTime.parse)
        end = c.lenient(String.self, .end).flatMap(PlanTime.parse)
        allDay = c.lenient(Bool.self, .allDay) ?? rawStart.map(TodoDatabase.isISODate) ?? false
        whyNotBusy = c.lenient(String.self, .whyNotBusy)
    }
}

public struct PlanBlock: Decodable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var overlapsFreeMarked: [PlanFreeMarked]

    enum CodingKeys: String, CodingKey { case start, end, overlapsFreeMarked = "overlaps_free_marked" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let start = c.lenient(String.self, .start).flatMap(PlanTime.parse),
              let end = c.lenient(String.self, .end).flatMap(PlanTime.parse) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "block without times"))
        }
        self.start = start
        self.end = end
        overlapsFreeMarked = c.lossyArray(.overlapsFreeMarked)
    }
}

public struct PlanConflict: Decodable, Equatable, Sendable {
    public var kind: String
    public var text: String
    public var refs: [String]
    public var stale: Bool

    enum CodingKeys: String, CodingKey { case kind, text, refs, stale }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.lenient(String.self, .kind) ?? ""
        text = try c.decode(String.self, forKey: .text)
        refs = c.lenient([String].self, .refs) ?? []
        stale = c.lenient(Bool.self, .stale) ?? false
    }

    /// Task ids this conflict names, read from refs such as "task:12".
    public var taskIDs: [Int64] {
        refs.compactMap { $0.hasPrefix("task:") ? Int64($0.dropFirst(5)) : nil }
    }

    /// Event ids this conflict names, read from refs such as "event:abc".
    public var eventIDs: [String] {
        refs.compactMap { $0.hasPrefix("event:") ? String($0.dropFirst(6)) : nil }
    }
}

public struct PlanMissedBlock: Decodable, Equatable, Sendable {
    public var eventID: String
    public var taskID: Int64
    public var taskTitle: String
    public var calendarID: String?
    public var start: Date?
    public var end: Date?
    public var minutes: Int?
    public var dueDate: String?
    public var dueTime: String?
    public var hasLaterBlock: Bool
    public var stale: Bool

    enum CodingKeys: String, CodingKey {
        case start, end, minutes, stale
        case eventID = "event_id", taskID = "task_id", taskTitle = "task_title", hasLaterBlock = "has_later_block"
        case calendarID = "calendar_id", dueDate = "due_date", dueTime = "due_time"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eventID = try c.decode(String.self, forKey: .eventID)
        taskID = try c.decode(Int64.self, forKey: .taskID)
        taskTitle = c.lenient(String.self, .taskTitle) ?? ""
        calendarID = c.lenient(String.self, .calendarID)
        start = c.lenient(String.self, .start).flatMap(PlanTime.parse)
        end = c.lenient(String.self, .end).flatMap(PlanTime.parse)
        minutes = c.lenient(Int.self, .minutes)
        dueDate = c.lenient(String.self, .dueDate)
        dueTime = c.lenient(String.self, .dueTime)
        hasLaterBlock = c.lenient(Bool.self, .hasLaterBlock) ?? false
        stale = c.lenient(Bool.self, .stale) ?? false
    }
}

/// A deadline long past its date with nothing recorded. The engine doesn't know whether it was missed, so this only ever asks.
public struct PlanToConfirm: Decodable, Equatable, Sendable {
    public var deadlineID: Int64
    public var title: String
    public var dueDate: String?

    enum CodingKeys: String, CodingKey { case title, deadlineID = "deadline_id", dueDate = "due_date" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deadlineID = try c.decode(Int64.self, forKey: .deadlineID)
        title = c.lenient(String.self, .title) ?? ""
        dueDate = c.lenient(String.self, .dueDate)
    }
}

public struct PlanLooksDone: Decodable, Equatable, Sendable {
    public var taskID: Int64
    public var evidence: String

    enum CodingKeys: String, CodingKey { case evidence, taskID = "task_id" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        taskID = try c.decode(Int64.self, forKey: .taskID)
        evidence = c.lenient(String.self, .evidence) ?? ""
    }
}

/// An agent's request only the owner can approve. The summary is untrusted text, already flattened to one line.
public struct PlanConfirmation: Decodable, Equatable, Sendable {
    public var id: String
    public var summary: String
    public var expiresAt: Date?

    enum CodingKeys: String, CodingKey { case id, summary, expiresAt = "expires_at" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        summary = c.lenient(String.self, .summary) ?? ""
        expiresAt = c.lenient(String.self, .expiresAt).flatMap(PlanTime.parse)
    }
}

/// The chat, email and Moodle intake, as far as the plan knows. Its sentences are fixed wording from the triage job, never raw text.
public struct PlanIntake: Decodable, Equatable, Sendable {
    /// When a run last finished, good or bad. Nil means none ever has.
    public var lastRun: Date?
    public var lastOK: Date?
    public var ok: Bool?
    /// The engine's own verdict, when it gives one.
    public var stale: Bool?
    /// "Chat and email suggestions are paused: Claude login expired".
    public var message: String?
    /// "Run claude auth login": only ever a step only the owner can do.
    public var fix: String?
    /// "Moodle dates aren't being read: last pull failed on 3 Nov".
    public var moodleMessage: String?
    /// Triage was never installed. Optional, so nothing about it is said.
    public var notConnected = false

    enum CodingKeys: String, CodingKey { case ok, stale, message, fix, moodle, status, lastRun = "last_run", lastOK = "last_ok", notConnected = "not_connected" }
    private struct Moodle: Decodable { var message: String? }

    public init(lastRun: Date? = nil, lastOK: Date? = nil, ok: Bool? = nil, stale: Bool? = nil, message: String? = nil, fix: String? = nil, moodleMessage: String? = nil) {
        self.lastRun = lastRun
        self.lastOK = lastOK
        self.ok = ok
        self.stale = stale
        self.message = message
        self.fix = fix
        self.moodleMessage = moodleMessage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastRun = c.lenient(String.self, .lastRun).flatMap(PlanTime.parse)
        lastOK = c.lenient(String.self, .lastOK).flatMap(PlanTime.parse)
        ok = c.lenient(Bool.self, .ok)
        stale = c.lenient(Bool.self, .stale)
        message = c.lenient(String.self, .message).flatMap { $0.isEmpty ? nil : $0 }
        fix = c.lenient(String.self, .fix).flatMap { $0.isEmpty ? nil : $0 }
        moodleMessage = c.lenient(Moodle.self, .moodle)?.message.flatMap { $0.isEmpty ? nil : $0 }
        notConnected = (c.lenient(Bool.self, .notConnected) ?? false) || c.lenient(String.self, .status) == notConnectedStatus
    }

    /// The engine's wording when there's no status file, which only means nothing has been installed yet.
    static let neverRanMessage = "Triage has never run"

    /// Past this with no clean run, suggestions have stopped arriving. The job runs hourly.
    public static let staleAfter: TimeInterval = 2 * 3600

    public var hasEverRun: Bool { lastRun != nil || lastOK != nil }

    /// True only once a real run has happened and then stopped keeping up. Before install there's nothing to have gone stale.
    public func hasGoneStale(now: Date) -> Bool {
        guard hasEverRun else { return false }
        if let stale { return stale }
        if ok == false { return true }
        guard let lastOK else { return true }
        return now.timeIntervalSince(lastOK) > Self.staleAfter
    }
}

public struct PlanFreeDay: Decodable, Equatable, Sendable {
    public var known: Bool
    public var blocks: [PlanBlock]

    enum CodingKeys: String, CodingKey { case known, blocks }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        known = c.lenient(Bool.self, .known) ?? true
        blocks = c.lossyArray(.blocks)
    }
}

/// The 7 days after today. Null days when the calendar is unknown, which reads as no free time here.
public struct PlanFreeWeek: Decodable, Equatable, Sendable {
    public var known: Bool
    public var days: [PlanFreeDay]

    enum CodingKeys: String, CodingKey { case known, days }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        known = c.lenient(Bool.self, .known) ?? false
        days = c.lossyArray(.days)
    }
}

public struct PlanConfig: Decodable, Equatable, Sendable {
    public var overdueGraceDays: Int?

    enum CodingKeys: String, CodingKey { case overdueGraceDays = "overdue_grace_days" }

    public init(from decoder: Decoder) throws {
        overdueGraceDays = try decoder.container(keyedBy: CodingKeys.self).lenient(Int.self, .overdueGraceDays)
    }
}

public struct PlanLanes: Decodable, Equatable, Sendable {
    public var today: [PlanItem]
    public var waiting: [PlanItem]
    public var later: [PlanItem]

    enum CodingKeys: String, CodingKey { case today, waiting, later }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        today = c.lossyArray(.today)
        waiting = c.lossyArray(.waiting)
        later = c.lossyArray(.later)
    }
}

public struct Plan: Decodable, Equatable, Sendable {
    public var schemaVersion: Int
    public var generatedAt: Date?
    public var dbPath: String?
    public var calendarKnown: Bool
    public var unverifiedCalendars: [String]
    public var staleSources: [String]
    public var sources: [String: PlanSourceStatus]
    public var nextUp: PlanNextUp?
    public var todayPicks: [PlanItem]
    public var lanes: PlanLanes?
    public var dueSoon: [PlanItem]
    public var overdue: [PlanItem]
    public var toConfirm: [PlanToConfirm]
    public var freeToday: PlanFreeDay?
    public var freeWeek: PlanFreeWeek?
    public var eventsToday: [PlanEvent]
    public var eventsWeek: [PlanEvent]
    public var config: PlanConfig?
    public var conflicts: [PlanConflict]
    public var missedBlocks: [PlanMissedBlock]
    public var looksDone: [PlanLooksDone]
    public var pendingConfirmations: [PlanConfirmation]
    /// The one filter for these: the engine's. The panel has no GitHub query of its own.
    public var repoIssues: [RepoIssue]
    public var intake: PlanIntake?
    /// Optional tools never installed on this Mac: "calendar", "github", "intake". Absent from engines that predate it, which means none.
    public var notConnectedSources: [String]

    enum CodingKeys: String, CodingKey {
        case sources, conflicts, overdue, lanes, config, intake
        case notConnectedSources = "not_connected_sources"
        case repoIssues = "repo_issues"
        case toConfirm = "to_confirm", freeWeek = "free_week", eventsToday = "events_today", eventsWeek = "events_week"
        case schemaVersion = "schema_version", generatedAt = "generated_at", calendarKnown = "calendar_known", dbPath = "db_path"
        case unverifiedCalendars = "unverified_calendars", pendingConfirmations = "pending_confirmations"
        case staleSources = "stale_sources", nextUp = "next_up", todayPicks = "today_picks", dueSoon = "due_soon"
        case freeToday = "free_today", missedBlocks = "missed_blocks", looksDone = "looks_done"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = c.lenient(Int.self, .schemaVersion) ?? 0
        generatedAt = c.lenient(String.self, .generatedAt).flatMap(PlanTime.parse)
        dbPath = c.lenient(String.self, .dbPath)
        calendarKnown = c.lenient(Bool.self, .calendarKnown) ?? false
        unverifiedCalendars = c.lenient([String].self, .unverifiedCalendars) ?? []
        staleSources = c.lenient([String].self, .staleSources) ?? []
        sources = c.lenient([String: PlanSourceStatus].self, .sources) ?? [:]
        nextUp = c.lenient(PlanNextUp.self, .nextUp)
        todayPicks = c.lossyArray(.todayPicks)
        lanes = c.lenient(PlanLanes.self, .lanes)
        dueSoon = c.lossyArray(.dueSoon)
        overdue = c.lossyArray(.overdue)
        toConfirm = c.lossyArray(.toConfirm)
        freeToday = c.lenient(PlanFreeDay.self, .freeToday)
        freeWeek = c.lenient(PlanFreeWeek.self, .freeWeek)
        eventsToday = c.lossyArray(.eventsToday)
        eventsWeek = c.lossyArray(.eventsWeek)
        config = c.lenient(PlanConfig.self, .config)
        conflicts = c.lossyArray(.conflicts)
        missedBlocks = c.lossyArray(.missedBlocks)
        looksDone = c.lossyArray(.looksDone)
        pendingConfirmations = c.lossyArray(.pendingConfirmations)
        repoIssues = c.lossyArray(.repoIssues)
        // The same report sits in both places. An engine that writes neither predates it, and that has to be said rather than read as a quiet inbox.
        intake = c.lenient(PlanIntake.self, .intake) ?? c.lenient(SourcesIntake.self, .sources)?.intake
        notConnectedSources = c.lenient([String].self, .notConnectedSources) ?? []
    }

    private struct SourcesIntake: Decodable {
        var intake: PlanIntake?
        enum CodingKeys: String, CodingKey { case intake }
        init(from decoder: Decoder) throws {
            intake = try decoder.container(keyedBy: CodingKeys.self).lenient(PlanIntake.self, .intake)
        }
    }

    public static let supportedSchemaVersion = 1
    /// The engine's own default, for a state file that doesn't say.
    public static let defaultOverdueGraceDays = 14

    public var overdueGraceDays: Int { config?.overdueGraceDays ?? Self.defaultOverdueGraceDays }

    public static func decode(_ data: Data) throws -> Plan { try JSONDecoder().decode(Plan.self, from: data) }

    /// True when the engine has flagged the calendar as out of date anywhere it reports it.
    public var calendarIsStale: Bool {
        (nextUp?.calendarStale ?? false) || (sources["calendar"]?.stale ?? false) || staleSources.contains("calendar")
    }

    /// The source's tool was never installed on this Mac. Never true for a source that is failing: stale wins, and looks as it always has.
    public func isNotConnected(_ source: String) -> Bool {
        guard notConnectedSources.contains(source) || sources[source]?.notConnected == true else { return false }
        return !(sources[source]?.stale ?? false) && !staleSources.contains(source)
    }

    /// No calendar tool at all: there are no times to vouch for, so nothing is out of date. Free time is still never shown as free.
    public var calendarNotConnected: Bool { !calendarKnown && isNotConnected("calendar") && !calendarIsStale }
}

enum Lossy<T: Decodable>: Decodable {
    case value(T), dropped
    init(from decoder: Decoder) throws {
        if let value = try? T(from: decoder) { self = .value(value) } else { self = .dropped }
    }
    var wrapped: T? { if case .value(let value) = self { return value } else { return nil } }
}

extension KeyedDecodingContainer {
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }

    func lossyArray<T: Decodable>(_ key: Key) -> [T] {
        (lenient([Lossy<T>].self, key) ?? []).compactMap(\.wrapped)
    }
}

public enum PlanTime {
    /// ISO 8601 with an offset, or a date-only all-day value read at local midnight.
    public static func parse(_ value: String) -> Date? {
        if let date = Formatters.iso8601(fractional: true).date(from: value) { return date }
        if let date = Formatters.iso8601(fractional: false).date(from: value) { return date }
        if let date = Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: TodoDatabase.timeZone, lenient: false).date(from: value) { return date }
        // SQLite's datetime('now'), which is UTC.
        return Formatters.date("yyyy-MM-dd HH:mm:ss", locale: "en_US_POSIX", timeZone: TimeZone(identifier: "UTC"), lenient: false).date(from: value)
    }
}

// MARK: - Sources

public enum AbsentReason: Equatable, Sendable {
    /// `unreadable` means nothing is rewriting it either. `unreadableRecent` was written moments ago, so the helper is running and will replace it within the minute.
    case noFile, unreadable, unreadableRecent, newerSchema, otherDatabase
    /// No plan because there is no engine on this Mac at all: the list works on its own, and nothing is said about a helper.
    case noEngine
}

public enum PlanReadout: Equatable, Sendable {
    case live(Plan)
    case aged(Plan, generatedAt: Date)
    case absent(AbsentReason)
}

public protocol PlanSource: Sendable {
    func read(now: Date) async -> PlanReadout
}

public enum RescheduleResult: Equatable, Sendable {
    case moved(start: Date, end: Date, changeID: String)
    case refused(String)
}

/// A stretch of a known free block, where a block of study time could go.
public struct PlanSlot: Equatable, Sendable {
    public let start: Date
    public let end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    public var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

public protocol PlanActions: Sendable {
    /// False hides "Find a new time" and "Block time" entirely.
    var canReschedule: Bool { get }
    func reschedule(calendarID: String, eventID: String, slot: PlanSlot) async -> RescheduleResult
    func blockTime(taskID: Int64, slot: PlanSlot) async -> RescheduleResult
    /// Only ever a tagged block whose task is closed, on his click. Answers with the change id, which "Undo" hands back.
    func removeBlock(calendarID: String, eventID: String) async -> EngineOutcome<String>
    func undoChange(id: String) async -> EngineOutcome<String>
    /// Answers with the change id, which "Undo" hands back.
    func updateDeadline(id: Int64, status: String) async -> EngineOutcome<String>
    func resolveConfirmation(id: String, approve: Bool) async -> EngineOutcome<String>
    func startBrief(_ target: StartTarget) async -> EngineOutcome<StartPlan>
}

/// For the snapshot renderer, which has no engine to call. `canReschedule` only decides whether the controls are drawn.
public struct NoPlanActions: PlanActions {
    public let canReschedule: Bool
    public init(canReschedule: Bool = false) { self.canReschedule = canReschedule }
    public func reschedule(calendarID: String, eventID: String, slot: PlanSlot) async -> RescheduleResult { .refused("Woozy Todo’s background helper isn’t connected.") }
    public func blockTime(taskID: Int64, slot: PlanSlot) async -> RescheduleResult { .refused("Woozy Todo’s background helper isn’t connected.") }
    public func removeBlock(calendarID: String, eventID: String) async -> EngineOutcome<String> { .failure("Woozy Todo’s background helper isn’t connected.") }
    public func undoChange(id: String) async -> EngineOutcome<String> { .failure("Woozy Todo’s background helper isn’t connected.") }
    public func updateDeadline(id: Int64, status: String) async -> EngineOutcome<String> { .failure("Woozy Todo’s background helper isn’t connected.") }
    public func resolveConfirmation(id: String, approve: Bool) async -> EngineOutcome<String> { .failure("Woozy Todo’s background helper isn’t connected.") }
    public func startBrief(_ target: StartTarget) async -> EngineOutcome<StartPlan> { .failure("Woozy Todo’s background helper isn’t connected.") }
}

public enum PlanFreshness {
    /// The engine's rule: past 3 minutes a dead watcher looks exactly like an old file.
    public static let agedAfter: TimeInterval = 3 * 60
    /// Past 6 hours, or from another day, no free-time or next-event claim survives.
    public static let deadAfter: TimeInterval = 6 * 3600
    /// A plan stamped further ahead than this can't vouch for now: one of the two clocks is wrong.
    public static let aheadAllowance: TimeInterval = 60

    public static func classify(_ plan: Plan, now: Date) -> PlanReadout {
        guard plan.schemaVersion <= Plan.supportedSchemaVersion else { return .absent(.newerSchema) }
        guard let generated = plan.generatedAt else { return .absent(.unreadable) }
        let age = now.timeIntervalSince(generated)
        return age > agedAfter || age < -aheadAllowance ? .aged(plan, generatedAt: generated) : .live(plan)
    }

    /// A calendar read that failed this recently, right after a good one, says nothing about the times yet. The next retry is 15 s away.
    public static let blipLasts: TimeInterval = 60
    public static let blipGoodReadWithin: TimeInterval = 5 * 60

    /// True while a failure is too young to change the pill. The header stays honest throughout: only the pill holds still.
    public static func calendarBlip(_ readout: PlanReadout, failingSince: Date?, now: Date) -> Bool {
        guard case .live(let plan) = readout, plan.calendarKnown, plan.calendarIsStale, let failingSince,
              let good = plan.sources["calendar"]?.verifiedAt else { return false }
        return now.timeIntervalSince(failingSince) < blipLasts && now.timeIntervalSince(good) < blipGoodReadWithin
    }

    /// True when the panel can't vouch for its times: no plan, an old one, or a calendar that hasn't loaded or has stopped loading.
    public static func isDegraded(_ readout: PlanReadout) -> Bool {
        switch readout {
        case .absent, .aged: return true
        // A calendar that was never connected isn't out of date. One that is connected and failing is, exactly as before.
        case .live(let plan): return plan.calendarNotConnected ? false : (!plan.calendarKnown || plan.calendarIsStale)
        }
    }
}

/// Asks a running watcher to poll now, by touching the file it watches. At most once per `minimumInterval`, and only where a home already exists.
public struct EngineRefreshFlag: Sendable {
    public let url: URL
    public static let minimumInterval: TimeInterval = 20

    public init(url: URL) { self.url = url }

    /// Beside the plan file, the same place engine/core.py reads it from.
    public init(planURL: URL) { self.url = planURL.deletingLastPathComponent().appendingPathComponent("refresh-request") }

    public static func shouldTouch(now: Date, last: Date?) -> Bool {
        guard let last else { return true }
        let gap = now.timeIntervalSince(last)
        return gap >= minimumInterval || gap < 0
    }

    /// Never creates the home: a missing one means no engine here to ask.
    @discardableResult
    public func touch(now: Date = Date()) -> Bool {
        let manager = FileManager.default
        let folderPath = TodoPlatformPaths.nativePath(for: url.deletingLastPathComponent())
        let filePath = TodoPlatformPaths.nativePath(for: url)
        guard manager.fileExists(atPath: folderPath) else { return false }
        if !manager.fileExists(atPath: filePath) { return manager.createFile(atPath: filePath, contents: nil) }
        return (try? manager.setAttributes([.modificationDate: now], ofItemAtPath: filePath)) != nil
    }
}

/// Reads ~/.woozy-todo/state.json. The poll only stats the file; it decodes off the main thread when mtime changes.
public actor FilePlanSource: PlanSource {
    public let url: URL
    /// The database this panel reads. A plan written from another one is never shown beside its rows.
    public let database: URL?
    private var lastMTime: Date?
    private var cached: Result<Plan, PlanDecodeFailure>?
    /// False when woozyctl isn’t installed: a missing state.json is then expected, not a stopped helper.
    public let engineInstalled: Bool

    struct PlanDecodeFailure: Error {}

    public init(url: URL = FilePlanSource.defaultURL(), database: URL? = nil, engineInstalled: Bool = true) {
        self.url = url
        self.database = database
        self.engineInstalled = engineInstalled
    }

    /// The same rule as engine home_dir(): WOOZY_TODO_HOME wins, a database copy gets `<copy>.home`, otherwise ~/.woozy-todo.
    public static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  homeDirectory: String = TodoPlatformPaths.homeDirectory()) -> URL {
        let home: String
        if let override = TodoPlatformPaths.environmentValue("WOOZY_TODO_HOME", in: environment), !override.isEmpty {
            home = TodoPlatformPaths.expandTilde(override)
        } else if let database = TodoPlatformPaths.environmentValue("WOOZY_TODO_DB", in: environment), !database.isEmpty,
                  samePath(TodoPlatformPaths.expandTilde(database),
                           TodoPlatformPaths.joining(homeDirectory, ".openclaw", "workspace", "woozy.db")) == false {
            home = TodoPlatformPaths.nativePath(for: URL(fileURLWithPath: TodoPlatformPaths.expandTilde(database)).standardizedFileURL) + ".home"
        } else {
            home = TodoPlatformPaths.joining(homeDirectory, ".woozy-todo")
        }
        return URL(fileURLWithPath: home).appendingPathComponent("state.json")
    }

    static func samePath(_ a: String, _ b: String) -> Bool {
        TodoPlatformPaths.samePath(a, b)
    }

    /// One-shot read for the snapshot renderer, with the same rules as the poll.
    public static func readOnce(url: URL, database: URL?, now: Date) -> PlanReadout {
        let nativePath = TodoPlatformPaths.nativePath(for: url)
        guard FileManager.default.fileExists(atPath: nativePath) else { return .absent(.noFile) }
        guard let data = try? Data(contentsOf: url), let plan = try? Plan.decode(data) else {
            let written = (try? FileManager.default.attributesOfItem(atPath: nativePath))?[.modificationDate] as? Date
            return .absent(unreadable(writtenAt: written, now: now))
        }
        return classify(plan, database: database, now: now)
    }

    /// Only a file nobody has rewritten says the helper has stopped. It rewrites at least every 60 s, and the engine's limit for that is about 3 minutes.
    static func unreadable(writtenAt: Date?, now: Date) -> AbsentReason {
        guard let writtenAt, now.timeIntervalSince(writtenAt) < PlanFreshness.agedAfter else { return .unreadable }
        return .unreadableRecent
    }

    private static func classify(_ plan: Plan, database: URL?, now: Date) -> PlanReadout {
        if let database, let written = plan.dbPath, !samePath(written, TodoPlatformPaths.nativePath(for: database)) { return .absent(.otherDatabase) }
        return PlanFreshness.classify(plan, now: now)
    }

    public func read(now: Date) async -> PlanReadout {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: TodoPlatformPaths.nativePath(for: url)),
              let mtime = attributes[.modificationDate] as? Date else {
            lastMTime = nil
            cached = nil
            return .absent(engineInstalled ? .noFile : .noEngine)
        }
        if mtime != lastMTime || cached == nil {
            lastMTime = mtime
            if let data = try? Data(contentsOf: url), let plan = try? Plan.decode(data) {
                cached = .success(plan)
            } else {
                cached = .failure(PlanDecodeFailure())
            }
        }
        guard case .success(let plan)? = cached else { return .absent(Self.unreadable(writtenAt: mtime, now: now)) }
        return Self.classify(plan, database: database, now: now)
    }
}

/// Fixed fixture for the --snapshot renderer and unit tests. Nothing on the normal launch path can construct it.
public struct SamplePlanSource: PlanSource {
    public let overrides: SamplePlan.Options
    public init(overrides: SamplePlan.Options = .init()) { self.overrides = overrides }

    public func read(now: Date) async -> PlanReadout { readSync(now: now) }

    public func readSync(now: Date) -> PlanReadout {
        guard let plan = try? Plan.decode(SamplePlan.json(now: now, overrides)) else { return .absent(.unreadable) }
        return PlanFreshness.classify(plan, now: now)
    }
}
