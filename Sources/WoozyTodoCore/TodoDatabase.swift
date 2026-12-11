// Reads the panel lanes and triage suggestions from woozy.db, and applies the explicit-click writes from docs/TODO-PANEL.md.
import Foundation

public struct TodoDatabase: Sendable {
    public static let timeZone = TimeZone(identifier: "Australia/Sydney") ?? .current
    public static let tasksWriterName = "woozy-todo"
    /// What an agent's add_task writes to tasks.context.
    public static let agentWriterName = "woozy-todo-agent"
    /// task_logs actions: he took a task whose day has come out of Today, for that day. The latest for the day wins; the engine reads the same rows.
    public static let keptOutAction = "kept_out_of_today"
    public static let returnedAction = "returned_to_today"

    public let url: URL
    let busyTimeoutMilliseconds: Int32

    /// `busyTimeoutMilliseconds` defaults to the 3000 ms the contract requires; tests shorten it.
    public init(url: URL, busyTimeoutMilliseconds: Int32 = 3000) {
        self.url = url
        self.busyTimeoutMilliseconds = busyTimeoutMilliseconds
    }

    func connect(readOnly: Bool) throws -> SQLiteConnection {
        try SQLiteConnection(url: url, readOnly: readOnly, busyTimeoutMilliseconds: busyTimeoutMilliseconds)
    }

    /// WOOZY_TODO_DB when set, otherwise the canonical database. The one place the to-do bar and Woozy Mail both get the path from,
    /// so they always open the same file; tests hand in their own environment.
    public static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  homeDirectory: String = TodoPlatformPaths.homeDirectory()) -> URL {
        if let override = TodoPlatformPaths.environmentValue("WOOZY_TODO_DB", in: environment), !override.isEmpty {
            return URL(fileURLWithPath: TodoPlatformPaths.expandTilde(override))
        }
        return URL(fileURLWithPath: homeDirectory)
            .appendingPathComponent(".openclaw")
            .appendingPathComponent("workspace")
            .appendingPathComponent("woozy.db")
    }

    /// Cheap change detector: inode, size, and nanosecond mtime of the database and its WAL via POSIX `stat` on Apple platforms
    /// (and `FileManager` attributes on Windows/Linux), avoiding 1-second mtime collisions without tripping on `-shm` read-lock updates.
    public func fingerprint() -> String {
        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS)
        [url.path, url.path + "-wal"].map { path -> String in
            var st = stat()
            guard stat(path, &st) == 0 else { return "-" }
            return "\(st.st_ino):\(st.st_size)@\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)"
        }.joined(separator: "|")
        #else
        let basePath = TodoPlatformPaths.nativePath(for: url)
        return [basePath, basePath + "-wal"].map { path -> String in
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return "-" }
            let size = TodoPlatformPaths.fileSize(in: attrs) ?? 0
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(size)@\(mtime)"
        }.joined(separator: "|")
        #endif
    }

    // MARK: Reads

    public func loadSnapshot(now: Date = Date()) throws -> PanelSnapshot {
        try SQLiteConnection.retryingBusy(budgetMilliseconds: busyTimeoutMilliseconds) {
            let connection = try connect(readOnly: true)
            try connection.execute("BEGIN DEFERRED")
            defer { try? connection.execute("COMMIT") }
            var snapshot = PanelSnapshot()

            let open = try loadOpenTasks(connection)
            let keptOut = try keptOutOfToday(connection, now: now)
            // A step that waits on another open task (a project's tree says what it comes after) can't be started yet, so it stays
            // off the list until what it waits on is done. One he put in Today by hand, or has started, is his call and stays.
            let waiting = try openWaitingTaskIDs(connection)
            let notYet = Set(open.map(\.task).filter { waiting.contains($0.id) && $0.section != "today" && $0.status != "in_progress" }.map(\.id))
            let listed = open.filter { !notYet.contains($0.task.id) }
            // Nothing is written: a task whose day has come only shows here, so nothing moves without a click.
            let today = todayLaneTasks(listed.map(\.task), keptOut: keptOut, now: now)
            let shownIDs = Set(today.map(\.id))
            for entry in listed {
                let task = entry.task
                if shownIDs.contains(task.id) || task.section == "today" {
                    continue
                } else if !(task.blockedReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                    snapshot.waiting.append(task)
                } else {
                    snapshot.later.append(task)
                }
            }
            snapshot.openTaskIDs = Set(open.map(\.task.id))
            snapshot.dueSoon = Self.dueWithinWindow(listed.map(\.task).filter { !shownIDs.contains($0.id) }, now: now)
            snapshot.today = today
            snapshot.keptOutOfToday = keptOut
            let done = try doneToday(connection, now: now)
            snapshot.doneToday = done.count
            snapshot.lastCompletion = done.last
            snapshot.subtasksDoneToday = done.subtasksByParent
            snapshot.taskStickies = try taskStickies(connection)
            // Any row at all, done or cancelled included, means he has been here before.
            snapshot.isBrandNew = try connection.rows("SELECT NOT EXISTS (SELECT 1 FROM tasks)") { $0.int(0) }.first == 1

            let intake = try connection.rows(
                """
                SELECT id, title, sender, classification, priority, reason, labels_json, occurred_at
                FROM automation_intake
                WHERE source = 'triage' AND state = 'new' AND is_current = 1
                ORDER BY CASE classification WHEN 'new' THEN 0 ELSE 1 END, priority DESC, occurred_at DESC, id
                """
            ) { row in
                Self.makeSuggestion(id: row.int(0), title: row.text(1) ?? "", sender: row.text(2), classification: row.text(3),
                                    priority: Int(row.int(4)), reason: row.text(5) ?? "", labelsJSON: row.text(6), occurredAt: row.text(7))
            }
            snapshot.suggestions = Array(intake.prefix(suggestionDisplayLimit))
            snapshot.suggestionsMore = max(0, intake.count - suggestionDisplayLimit)
            snapshot.hiddenSuggestionIsReal = intake.dropFirst(suggestionDisplayLimit).contains { !$0.isQuestion }
            return snapshot
        }
    }

    /// Lightweight Today-only read: returns the exact same Today lane tasks as `loadSnapshot(now:).today` while skipping
    /// `doneToday`, `taskStickies`, `isBrandNew`, and `automation_intake` suggestion queries.
    public func loadTodayTasks(now: Date = Date()) throws -> [TodoTask] {
        try SQLiteConnection.retryingBusy(budgetMilliseconds: busyTimeoutMilliseconds) {
            let connection = try connect(readOnly: true)
            try connection.execute("BEGIN DEFERRED")
            defer { try? connection.execute("COMMIT") }
            let candidates = try loadOpenTasks(connection, onlyTodayCandidatesFor: now)
            guard !candidates.isEmpty else { return [] }
            let keptOut = try keptOutOfToday(connection, now: now)
            let waiting = try openWaitingTaskIDs(connection)
            let listed = candidates.filter { !(waiting.contains($0.task.id) && $0.task.section != "today" && $0.task.status != "in_progress") }
            return todayLaneTasks(listed.map(\.task), keptOut: keptOut, now: now)
        }
    }

    private func loadOpenTasks(_ connection: SQLiteConnection, onlyTodayCandidatesFor now: Date? = nil) throws -> [(task: TodoTask, sortOrder: Int64)] {
        let extraFilter: String
        let values: [SQLValue]
        if let now {
            extraFilter = " AND (t.section = 'today' OR (t.due_date IS NOT NULL AND t.due_date <= ?))"
            values = [.text(isoDay(now))]
        } else {
            extraFilter = ""
            values = []
        }
        return try connection.rows(
            """
            SELECT t.id, t.title, t.section, t.status, t.priority, t.due_date, t.blocked_reason, COALESCE(t.sort_order, 0),
                   p.name, t.context, t.description, origin.sender, origin.labels_json, t.due_time, t.estimated_minutes, t.recurring,
                   (SELECT MAX(l.created_at) FROM task_logs l WHERE l.task_id = t.id AND l.to_status = 'in_progress'
                      AND COALESCE(l.from_status, '') != 'in_progress'),
                   t.parent_id
            FROM tasks t
            LEFT JOIN projects p ON p.id = t.project_id
            LEFT JOIN automation_intake origin ON origin.id = (
                SELECT MAX(ai.id) FROM automation_intake ai WHERE ai.linked_task_id = t.id AND ai.source = 'triage')
            WHERE t.status IN ('todo', 'in_progress')\(extraFilter)
            """,
            values
        ) { row in
            (task: TodoTask(id: row.int(0), title: row.text(1) ?? "", section: row.text(2), status: row.text(3) ?? "todo",
                            priority: row.text(4) ?? "medium", dueDate: row.text(5), dueTime: row.text(13),
                            estimatedMinutes: row.text(14).flatMap { Int($0) }, blockedReason: row.text(6),
                            projectName: row.text(8), context: row.text(9), taskDescription: row.text(10),
                            originSender: Self.cleanSender(row.text(11)), originURL: Self.httpsLink(labelsJSON: row.text(12)), recurring: row.text(15), startedAt: Self.logDate(row.text(16)),
                            parentID: row.isNull(17) ? nil : row.int(17)),
             sortOrder: row.int(7))
        }.sorted(by: Self.taskOrder)
    }

    private func openWaitingTaskIDs(_ connection: SQLiteConnection) throws -> Set<Int64> {
        Set(try connection.rows(
            """
            SELECT DISTINCT d.task_id FROM task_dependencies d JOIN tasks earlier ON earlier.id = d.dependency_task_id
            WHERE earlier.status IN ('todo', 'in_progress')
            """) { $0.int(0) })
    }

    /// Tasks he has kept out of Today for this Sydney day, from task_logs. The latest row for a task decides, so an undo brings it back.
    private func keptOutOfToday(_ connection: SQLiteConnection, now: Date) throws -> Set<Int64> {
        let formatter = Formatters.date("yyyy-MM-dd HH:mm:ss", locale: "en_US_POSIX", timeZone: TimeZone(identifier: "UTC"), gregorian: false)
        let rows = try connection.rows(
            "SELECT task_id, action, created_at FROM task_logs WHERE action IN (?, ?) AND created_at >= ? ORDER BY id",
            [.text(Self.keptOutAction), .text(Self.returnedAction), .text(formatter.string(from: now.addingTimeInterval(-48 * 3600)))]
        ) { (id: $0.int(0), action: $0.text(1), at: $0.text(2) ?? "") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.timeZone
        var kept: Set<Int64> = []
        for row in rows {
            guard let date = formatter.date(from: String(row.at.prefix(19))), calendar.isDate(date, inSameDayAs: now) else { continue }
            if row.action == Self.keptOutAction { kept.insert(row.id) } else { kept.remove(row.id) }
        }
        return kept
    }

    /// Today's done count, and the newest of those rows, counting top-level tasks only. A done subtask whose parent is open, or was
    /// finished today too, belongs to that parent: it's counted in the parent's "1/3" instead (docs/TODO-PANEL.md, Subtasks).
    private func doneToday(_ connection: SQLiteConnection, now: Date) throws -> (count: Int, last: LastCompletion?, subtasksByParent: [Int64: Int]) {
        let formatter = Formatters.date("yyyy-MM-dd HH:mm:ss", locale: "en_US_POSIX", timeZone: TimeZone(identifier: "UTC"), gregorian: false)
        let floor = formatter.string(from: now.addingTimeInterval(-48 * 3600))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.timeZone
        func isToday(_ stamp: String?) -> Date? {
            guard let stamp, let date = formatter.date(from: String(stamp.prefix(19))), calendar.isDate(date, inSameDayAs: now) else { return nil }
            return date
        }
        let rows = try connection.rows(
            // A task in Today by its date counts when it's done, the same as one he picked.
            """
            SELECT t.completed_at, t.id, t.title, p.status, p.completed_at, (p.parent_id IS NULL) FROM tasks t LEFT JOIN tasks p ON p.id = t.parent_id
            WHERE t.status = 'done' AND (t.section = 'today' OR t.due_date <= ?) AND t.completed_at >= ?
            """,
            [.text(isoDay(now)), .text(floor)]
        ) { (stamp: $0.text(0) ?? "", id: $0.int(1), title: $0.text(2) ?? "", parent: $0.text(3), parentDone: $0.text(4), parentTop: $0.int(5) == 1) }
        let today = rows.compactMap { row -> LastCompletion? in
            guard let date = isToday(row.stamp) else { return nil }
            if Self.belongsToParent(status: row.parent, completedToday: isToday(row.parentDone) != nil, parentIsTopLevel: row.parentTop) { return nil }
            return LastCompletion(id: row.id, title: row.title, completedAt: date)
        }
        let last = today.max { $0.completedAt != $1.completedAt ? $0.completedAt < $1.completedAt : $0.id < $1.id }
        let children = try connection.rows(
            """
            SELECT c.parent_id, c.completed_at FROM tasks c JOIN tasks p ON p.id = c.parent_id
            WHERE c.status = 'done' AND c.completed_at >= ? AND p.status IN ('todo', 'in_progress')
            """,
            [.text(floor)]
        ) { (parent: $0.int(0), stamp: $0.text(1)) }
        var byParent: [Int64: Int] = [:]
        for child in children where isToday(child.stamp) != nil { byParent[child.parent, default: 0] += 1 }
        return (today.count, last, byParent)
    }

    /// A done task is a subtask, not a task of the day, while its parent is open, or when the two were finished the same day.
    static func belongsToParent(status: String?, completedToday: Bool, parentIsTopLevel: Bool) -> Bool {
        guard let status, parentIsTopLevel else { return false }
        return status == "todo" || status == "in_progress" || (status == "done" && completedToday)
    }

    static func taskOrder(_ a: (task: TodoTask, sortOrder: Int64), _ b: (task: TodoTask, sortOrder: Int64)) -> Bool {
        func rank(_ priority: String) -> Int {
            ["critical": 0, "high": 1, "medium": 2, "low": 3][priority] ?? 2
        }
        let (x, y) = (a.task, b.task)
        // The engine's order, as near as this file can get with no plan: what's due comes first, whatever its label says.
        switch (x.dueDate, y.dueDate) {
        case let (l?, r?) where l != r: return l < r
        case (.some, .none): return true
        case (.none, .some): return false
        default: break
        }
        if rank(x.priority) != rank(y.priority) { return rank(x.priority) < rank(y.priority) }
        if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
        return x.id < y.id
    }

    /// Open tasks outside Today that are overdue or due within the window, soonest first. Unreadable dates are skipped.
    static func dueWithinWindow(_ tasks: [TodoTask], now: Date) -> [TodoTask] {
        tasks.compactMap { task -> (TodoTask, Int)? in
            guard task.section != "today", let days = dueDays(task.dueDate, now: now), days <= dueWindowDays else { return nil }
            return (task, days)
        }
        .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.id < $1.0.id }
        .map(\.0)
    }

    static func cleanSender(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Triage text is untrusted: only https links with a host are ever opened.
    static func httpsLink(_ raw: String?) -> URL? {
        guard let raw, let parsed = URL(string: raw), parsed.scheme?.lowercased() == "https", parsed.host != nil else { return nil }
        return parsed
    }

    static func httpsLink(labelsJSON: String?) -> URL? {
        guard let data = labelsJSON?.data(using: .utf8),
              let labels = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return httpsLink(labels["url"] as? String)
    }

    /// occurred_at as triage writes it, with an offset, or as SQLite's datetime('now') writes it, in UTC. Anything else is no date at all.
    /// A task_logs timestamp, stored in UTC as "yyyy-MM-dd HH:mm:ss".
    static func logDate(_ raw: String?) -> Date? {
        guard let raw, raw.count >= 19 else { return nil }
        let formatter = Formatters.date("yyyy-MM-dd HH:mm:ss", locale: "en_US_POSIX", timeZone: TimeZone(identifier: "UTC"), gregorian: false)
        return formatter.date(from: String(raw.prefix(19)).replacingOccurrences(of: "T", with: " "))
    }

    static func occurredDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        if let parsed = PlanTime.parse(raw) { return parsed }
        return Formatters.date("yyyy-MM-dd HH:mm:ss", locale: "en_US_POSIX", timeZone: TimeZone(identifier: "UTC"), gregorian: false).date(from: raw)
    }

    static func makeSuggestion(id: Int64, title: String, sender: String?, classification: String?, priority: Int,
                               reason: String, labelsJSON: String?, occurredAt: String? = nil) -> Suggestion {
        var url: URL?
        var dueDate: String?
        var project: String?
        var isQuestion = false
        var about: [Int64] = []
        if let data = labelsJSON?.data(using: .utf8),
           let labels = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            url = httpsLink(labels["url"] as? String)
            dueDate = (labels["due_date"] as? String).flatMap { Self.isISODate($0) ? $0 : nil }
            project = (labels["project"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            isQuestion = labels["question"] as? Bool ?? false
            about = (labels["about_task_ids"] as? [Any] ?? []).compactMap(Self.jsonInt64)
        }
        let origin = cleanSender(sender) ?? "Triage"
        return Suggestion(id: id, title: title, origin: origin, isMaybe: classification != "new", priority: priority,
                          reason: reason, url: url, dueDate: dueDate, project: project, isQuestion: isQuestion, occurredAt: occurredDate(occurredAt), aboutTaskIDs: about)
    }

    private static func jsonInt64(_ value: Any) -> Int64? {
        #if canImport(CoreFoundation) && !os(Windows)
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.int64Value }
        #else
        if type(of: value) == Bool.self { return nil }
        if type(of: value) == Int64.self, let v = value as? Int64 { return v }
        if type(of: value) == Int.self, let v = value as? Int { return Int64(v) }
        if type(of: value) == Double.self, let v = value as? Double, v.isFinite { return Int64(v) }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode != "B" && typeCode != "c" { return number.int64Value }
        }
        #endif
        return nil
    }

    static func isISODate(_ value: String) -> Bool {
        // No zone set, as before: the formatter's default, the system's.
        Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: nil, lenient: false).date(from: value) != nil
    }
}
