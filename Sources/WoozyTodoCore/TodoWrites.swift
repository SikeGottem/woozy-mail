// Explicit-click writes (add, complete with repeat roll-over, undo, move, accept, dismiss), each in one transaction with a task_logs row.
import Foundation

extension TodoDatabase {
    private static let openStatuses = "('todo', 'in_progress')"

    // MARK: Tasks

    /// Adds a task to this_week, or to Today when `toToday` is set. A date comes only from what he typed.
    /// `keepOutOfToday` is the Add to Later button on a task already due: it stays out of the Today lane for the day.
    /// `recurring` is a stored repeat rule; it only counts with a due date, the first one.
    @discardableResult
    public func addTask(title rawTitle: String, toToday: Bool = false, dueDate: String? = nil, dueTime: String? = nil,
                        keepOutOfToday: Bool = false, recurring: String? = nil) throws -> Int64 {
        let title = Self.cleanTitle(rawTitle)
        guard title.count >= 2 else { throw TodoError.invalidTitle }
        let date = dueDate.flatMap { Self.isISODate($0) ? $0 : nil }
        let rule = date == nil ? nil : RepeatRule(stored: recurring, anchor: date)?.stored
        let connection = try connect(readOnly: false)
        return try connection.transaction {
            if let existing = try duplicateOpenTask(connection, title: title) { throw TodoError.duplicateOpenTask(existing) }
            try connection.run(
                """
                INSERT INTO tasks (title, status, priority, due_date, due_time, section, context, is_focus, recurring)
                VALUES (?, 'todo', 'medium', ?, ?, ?, 'woozy-todo', 0, ?)
                """,
                [.text(title), SQLValue(date), SQLValue(date == nil ? nil : dueTime), .text(toToday ? "today" : "this_week"), SQLValue(rule)]
            )
            let taskID = connection.lastInsertRowID
            try writeLog(connection, taskID: taskID, action: "created", from: nil, to: "todo",
                         note: "Created from the Woozy Todo panel by explicit user action." + (date.map { " Due date \($0), from the text he typed." } ?? "")
                            + (rule.flatMap { RepeatRule(stored: $0) }.map { " Repeats \($0.words)." } ?? ""))
            if keepOutOfToday, date != nil { try writeKeptOut(connection, taskID: taskID, status: "todo") }
            return taskID
        }
    }

    /// Marks a task done, and puts the next one in place when it repeats. Returns the status it had so the caller can offer an undo.
    /// A parent's open subtasks are completed with it, in the same transaction (docs/TODO-PANEL.md, Subtasks, Completing).
    @discardableResult
    public func complete(taskID: Int64, now: Date = Date()) throws -> String {
        try completeWithSubtasks(taskID: taskID, now: now).previousStatus
    }

    /// The same click, saying which subtasks went with it and the status each had, so an undo can restore every one.
    @discardableResult
    public func completeWithSubtasks(taskID: Int64, now: Date = Date()) throws -> Completion {
        let connection = try connect(readOnly: false)
        return try connection.transaction {
            guard let status = try taskStatus(connection, taskID: taskID) else { throw TodoError.taskNotFound }
            guard status == "todo" || status == "in_progress" else { throw TodoError.taskNotOpen }
            try markDone(connection, taskID: taskID, from: status, note: "Completed from the Woozy Todo panel by explicit user action.")
            let children = try openSubtasks(connection, of: taskID)
            for child in children {
                try markDone(connection, taskID: child.id, from: child.previousStatus,
                             note: "Completed with its parent #\(taskID) from the Woozy Todo panel by explicit user action.")
            }
            // The successor of a repeating parent starts with no subtasks: the roll-over copies no parent_id and moves none.
            try rollOver(connection, taskID: taskID, now: now)
            for child in children { try rollOver(connection, taskID: child.id, now: now) }
            return Completion(previousStatus: status, subtasks: children)
        }
    }

    func markDone(_ connection: SQLiteConnection, taskID: Int64, from status: String, note: String) throws {
        try writeLog(connection, taskID: taskID, action: "completed", from: status, to: "done", note: note)
        try connection.run(
            """
            UPDATE tasks SET status = 'done', completed_at = datetime('now'), completed_by = ?,
                             updated_at = datetime('now')
            WHERE id = ?
            """,
            [.text(Self.tasksWriterName), .int(taskID)]
        )
    }

    func openSubtasks(_ connection: SQLiteConnection, of taskID: Int64) throws -> [CompletedSubtask] {
        try connection.rows("SELECT id, status FROM tasks WHERE parent_id = ? AND id != ? AND status IN \(Self.openStatuses) ORDER BY id",
                            [.int(taskID), .int(taskID)]) {
            CompletedSubtask(id: $0.int(0), previousStatus: $0.text(1) ?? "todo")
        }
    }

    /// The next repeat, in the same transaction as the completion (docs/TODO-PANEL.md, Rolling over). Nil when the task doesn't repeat.
    @discardableResult
    func rollOver(_ connection: SQLiteConnection, taskID: Int64, now: Date) throws -> Int64? {
        guard let row = try connection.rows("SELECT title, due_date, recurring, project_id FROM tasks WHERE id = ?", [.int(taskID)], {
            (title: $0.text(0) ?? "", due: $0.text(1), recurring: $0.text(2), projectID: $0.isNull(3) ? nil : $0.int(3))
        }).first, let raw = row.recurring, let rule = RepeatRule(stored: raw, anchor: row.due),
              let next = rule.next(afterDue: row.due, today: isoDay(now)) else { return nil }
        let projectVal: SQLValue = row.projectID.map(SQLValue.int) ?? .null
        let existing = try connection.rows(
            """
            SELECT id, due_date FROM tasks
            WHERE lower(trim(title)) = lower(trim(?)) AND project_id IS ? AND recurring IN (?, ?) AND status IN \(Self.openStatuses) AND id != ?
            ORDER BY id LIMIT 1
            """,
            [.text(row.title), projectVal, .text(raw), .text(rule.stored), .int(taskID)]
        ) { (id: $0.int(0), due: $0.text(1)) }.first
        if let existing {
            try writeLog(connection, taskID: taskID, action: Self.recurredAction, from: "done", to: "done",
                         note: "Next repeat is #\(existing.id), due \(existing.due ?? next).")
            return nil
        }
        try connection.run(
            """
            INSERT INTO tasks (title, description, project_id, status, priority, due_date, due_time, estimated_minutes, section,
                               category, context, assigned_to, is_focus, sort_order, recurring)
            SELECT title, description, project_id, 'todo', priority, ?, due_time, estimated_minutes, 'this_week',
                   category, context, assigned_to, 0, sort_order, ?
            FROM tasks WHERE id = ?
            """,
            [.text(next), .text(rule.stored), .int(taskID)]
        )
        let newID = connection.lastInsertRowID
        try writeLog(connection, taskID: newID, action: "created", from: nil, to: "todo", note: "Next repeat of #\(taskID).")
        try writeLog(connection, taskID: taskID, action: Self.recurredAction, from: "done", to: "done", note: "Next repeat is #\(newID), due \(next).")
        return newID
    }

    /// Undoing a completion takes back the repeat it made, while nobody has touched it.
    private func undoRollOver(_ connection: SQLiteConnection, taskID: Int64, restored: String) throws {
        guard let last = try connection.rows(
            "SELECT action, note FROM task_logs WHERE task_id = ? AND action IN (?, ?) ORDER BY id DESC LIMIT 1",
            [.int(taskID), .text(Self.recurredAction), .text(Self.recurrenceUndoneAction)]
        ) { (action: $0.text(0), note: $0.text(1) ?? "") }.first, last.action == Self.recurredAction,
              let hash = last.note.firstIndex(of: "#"),
              let nextID = Int64(last.note[last.note.index(after: hash)...].prefix(while: \.isNumber)) else { return }
        let status = try taskStatus(connection, taskID: nextID)
        let notes = try connection.rows("SELECT action, note FROM task_logs WHERE task_id = ? ORDER BY id", [.int(nextID)]) {
            (action: $0.text(0), note: $0.text(1))
        }
        guard status == "todo", notes.count == 1, notes[0].action == "created", notes[0].note == "Next repeat of #\(taskID)." else { return }
        try writeLog(connection, taskID: nextID, action: Self.recurrenceUndoneAction, from: "todo", to: "skipped",
                     note: "Its completion of #\(taskID) was undone from the Woozy Todo panel, so this repeat isn't needed.")
        try connection.run("UPDATE tasks SET status = 'skipped', updated_at = datetime('now') WHERE id = ?", [.int(nextID)])
        try writeLog(connection, taskID: taskID, action: Self.recurrenceUndoneAction, from: restored, to: restored,
                     note: "Repeat #\(nextID) taken back with the undo.")
    }

    static let recurredAction = "recurred"
    static let recurrenceUndoneAction = "recurrence_undone"

    /// Reverses a completion made by this panel; refuses if someone else completed or changed the task. `subtasks` are the ones that
    /// went with it: each comes back too, in the same transaction, unless someone else has since changed it.
    public func undoComplete(taskID: Int64, restoringStatus: String = "todo", subtasks: [CompletedSubtask] = []) throws {
        let connection = try connect(readOnly: false)
        try connection.transaction {
            guard try reopen(connection, taskID: taskID, restoringStatus: restoringStatus) else { throw TodoError.undoNotAllowed }
            for child in subtasks { _ = try reopen(connection, taskID: child.id, restoringStatus: child.previousStatus) }
        }
    }

    /// False, with nothing written, when the task isn't one this panel completed.
    private func reopen(_ connection: SQLiteConnection, taskID: Int64, restoringStatus: String) throws -> Bool {
        let restored = restoringStatus == "in_progress" ? "in_progress" : "todo"
        let row = try connection.rows("SELECT status, completed_by, section FROM tasks WHERE id = ?", [.int(taskID)]) {
            (status: $0.text(0), by: $0.text(1), section: $0.text(2))
        }.first
        guard let row else { throw TodoError.taskNotFound }
        guard row.status == "done", row.by == Self.tasksWriterName else { return false }
        try writeLog(connection, taskID: taskID, action: "uncompleted", from: "done", to: restored,
                     note: "Completion undone from the Woozy Todo panel by explicit user action.")
        try connection.run(
            """
            UPDATE tasks SET status = ?, completed_at = NULL, completed_by = NULL, updated_at = datetime('now')
            WHERE id = ?
            """,
            [.text(restored), .int(taskID)]
        )
        try undoRollOver(connection, taskID: taskID, restored: restored)
        return true
    }

    // MARK: Subtasks

    /// Makes a task a subtask of `parentID`, changing `parent_id` only. The one-level rules are checked here as well as in the panel.
    /// Returns the parent_id it had, for the undo.
    @discardableResult
    public func nest(taskID: Int64, under parentID: Int64) throws -> Int64? {
        let connection = try connect(readOnly: false)
        return try connection.transaction {
            let previous = try checkNest(connection, taskID: taskID, under: parentID, refuseSame: true)
            try setParent(connection, taskID: taskID, to: parentID, from: previous)
            return previous
        }
    }

    /// Makes a subtask an ordinary task again. Returns the parent it had.
    @discardableResult
    public func unnest(taskID: Int64) throws -> Int64 {
        let connection = try connect(readOnly: false)
        return try connection.transaction {
            let row = try openParentRow(connection, taskID: taskID)
            guard let parent = row.parent else { throw TodoError.nestRefused(.notSubtask) }
            try setParent(connection, taskID: taskID, to: nil, from: parent)
            return parent
        }
    }

    /// Undoes a nest while nobody has moved the task since: it goes back to the parent it had, or to none.
    public func undoNest(taskID: Int64, parentID: Int64, previousParentID: Int64?) throws {
        let connection = try connect(readOnly: false)
        try connection.transaction {
            let row = try openParentRow(connection, taskID: taskID)
            guard row.parent == parentID else { throw TodoError.undoNotAllowed }
            // A parent that has closed since only ever held it as a plain task, so putting the old value back changes nothing on show.
            if let previousParentID, try isOpen(connection, previousParentID) {
                _ = try checkNest(connection, taskID: taskID, under: previousParentID, refuseSame: false)
            }
            try setParent(connection, taskID: taskID, to: previousParentID, from: parentID)
        }
    }

    /// Undoes an un-nest while it's still a task of its own and the parent can still take it.
    public func undoUnnest(taskID: Int64, parentID: Int64) throws {
        let connection = try connect(readOnly: false)
        try connection.transaction {
            let row = try openParentRow(connection, taskID: taskID)
            guard row.parent == nil else { throw TodoError.undoNotAllowed }
            _ = try checkNest(connection, taskID: taskID, under: parentID, refuseSame: true)
            try setParent(connection, taskID: taskID, to: parentID, from: nil)
        }
    }

    private func openParentRow(_ connection: SQLiteConnection, taskID: Int64) throws -> (status: String, parent: Int64?) {
        let row = try connection.rows("SELECT status, parent_id FROM tasks WHERE id = ?", [.int(taskID)]) {
            (status: $0.text(0) ?? "", parent: $0.isNull(1) ? nil : $0.int(1))
        }.first
        guard let row else { throw TodoError.taskNotFound }
        guard row.status == "todo" || row.status == "in_progress" else { throw TodoError.taskNotOpen }
        return row
    }

    /// The one-level rules, against the database as it is now. Returns the task's current parent_id.
    private func checkNest(_ connection: SQLiteConnection, taskID: Int64, under parentID: Int64, refuseSame: Bool) throws -> Int64? {
        if taskID == parentID { throw TodoError.nestRefused(.itself) }
        let task = try openParentRow(connection, taskID: taskID)
        let parent = try openParentRow(connection, taskID: parentID)
        if let grand = parent.parent, try isOpen(connection, grand) {
            throw TodoError.nestRefused(grand == taskID ? .ownSubtask : .parentIsSubtask)
        }
        let children = try connection.rows("SELECT COUNT(*) FROM tasks WHERE parent_id = ? AND id != ? AND status IN \(Self.openStatuses)",
                                           [.int(taskID), .int(taskID)]) { $0.int(0) }.first ?? 0
        if children > 0 { throw TodoError.nestRefused(.hasSubtasks) }
        if refuseSame, task.parent == parentID { throw TodoError.nestRefused(.alreadyThere) }
        return task.parent
    }

    private func isOpen(_ connection: SQLiteConnection, _ taskID: Int64) throws -> Bool {
        let status = try taskStatus(connection, taskID: taskID)
        return status == "todo" || status == "in_progress"
    }

    /// parent_id and nothing else, with its log row. Section, due date, status and repeat rule are left alone.
    private func setParent(_ connection: SQLiteConnection, taskID: Int64, to parentID: Int64?, from previous: Int64?) throws {
        let status = try taskStatus(connection, taskID: taskID) ?? "todo"
        if let parentID {
            try writeLog(connection, taskID: taskID, action: Self.nestedAction, from: status, to: status, note: "Made a subtask of #\(parentID).")
        } else if let previous {
            try writeLog(connection, taskID: taskID, action: Self.unnestedAction, from: status, to: status, note: "No longer a subtask of #\(previous).")
        }
        try connection.run("UPDATE tasks SET parent_id = ?, updated_at = datetime('now') WHERE id = ?",
                           [parentID.map { .int($0) } ?? .null, .int(taskID)])
    }

    public static let nestedAction = "nested"
    public static let unnestedAction = "unnested"

    /// Moves an open task into Today. Returns the section it came from.
    @discardableResult
    public func moveToToday(taskID: Int64) throws -> String? {
        let connection = try connect(readOnly: false)
        return try connection.transaction {
            let row = try connection.rows("SELECT status, section FROM tasks WHERE id = ?", [.int(taskID)]) {
                (status: $0.text(0), section: $0.text(1))
            }.first
            guard let row else { throw TodoError.taskNotFound }
            guard row.status == "todo" || row.status == "in_progress" else { throw TodoError.taskNotOpen }
            if row.section == "today" { return "today" }
            try setSection(connection, taskID: taskID, status: row.status ?? "todo", from: row.section, to: "today")
            return row.section
        }
    }

    private func openRow(_ connection: SQLiteConnection, taskID: Int64) throws -> (status: String, section: String?) {
        let row = try connection.rows("SELECT status, section FROM tasks WHERE id = ?", [.int(taskID)]) {
            (status: $0.text(0) ?? "", section: $0.text(1))
        }.first
        guard let row else { throw TodoError.taskNotFound }
        guard row.status == "todo" || row.status == "in_progress" else { throw TodoError.taskNotOpen }
        return row
    }

    /// Moves a task out of Today, to this_week unless an undo names the section it came from. Only the section changes.
    /// A task whose day has come would show straight back, so he's also recorded as keeping it out for the rest of this Sydney day.
    public func moveOutOfToday(taskID: Int64, toSection: String? = nil, now: Date = Date()) throws {
        let connection = try connect(readOnly: false)
        try connection.transaction {
            let row = try connection.rows("SELECT status, section, due_date FROM tasks WHERE id = ?", [.int(taskID)]) {
                (status: $0.text(0), section: $0.text(1), due: $0.text(2))
            }.first
            guard let row else { throw TodoError.taskNotFound }
            guard row.status == "todo" || row.status == "in_progress" else { throw TodoError.taskNotOpen }
            if row.section == "today" {
                try setSection(connection, taskID: taskID, status: row.status ?? "todo", from: "today", to: toSection ?? "this_week")
            }
            if toSection == nil, (dueDays(row.due, now: now) ?? 1) <= 0 {
                try writeKeptOut(connection, taskID: taskID, status: row.status ?? "todo", at: now)
            }
        }
    }

    /// Undoes keeping a task out for the day: it shows in Today again by its date. Its section never changed, so nothing else does.
    public func returnToToday(taskID: Int64) throws {
        let connection = try connect(readOnly: false)
        try connection.transaction {
            let row = try openRow(connection, taskID: taskID)
            try writeLog(connection, taskID: taskID, action: Self.returnedAction, from: row.status, to: row.status,
                         note: "Back in Today by its date, from the Woozy Todo panel by explicit user action.")
        }
    }

    private func writeKeptOut(_ connection: SQLiteConnection, taskID: Int64, status: String, at now: Date? = nil) throws {
        try writeLog(connection, taskID: taskID, action: Self.keptOutAction, from: status, to: status,
                     note: "Kept out of Today for the day, from the Woozy Todo panel by explicit user action.",
                     createdAt: now)
    }

    // MARK: Suggestions

    /// Promotes a triage suggestion to a real task and links it. Goes to this_week, or Today when `toToday` is set. Returns the task id.
    @discardableResult
    public func accept(suggestionID: Int64, toToday: Bool = false) throws -> Int64 {
        let connection = try connect(readOnly: false)
        return try connection.transaction {
            let row = try connection.rows(
                """
                SELECT title, sender, priority, reason, labels_json FROM automation_intake
                WHERE id = ? AND source = 'triage' AND state = 'new'
                """,
                [.int(suggestionID)]
            ) { (title: $0.text(0) ?? "", sender: $0.text(1), priority: Int($0.int(2)), reason: $0.text(3) ?? "",
                 labels: $0.text(4)) }.first
            guard let row else { throw TodoError.suggestionGone }
            let title = Self.cleanTitle(row.title)
            guard title.count >= 2 else { throw TodoError.invalidTitle }
            let suggestion = Self.makeSuggestion(id: suggestionID, title: title, sender: row.sender, classification: "new",
                                                 priority: row.priority, reason: row.reason, labelsJSON: row.labels)
            let taskID: Int64
            if let existing = try duplicateOpenTask(connection, title: title) {
                taskID = existing
                try writeLog(connection, taskID: taskID, action: "suggestion_linked", from: nil, to: nil,
                             note: "Triage suggestion #\(suggestionID) accepted from the Woozy Todo panel; matched this open task.")
                if toToday {
                    let existingRow = try openRow(connection, taskID: existing)
                    if existingRow.section != "today" {
                        try setSection(connection, taskID: existing, status: existingRow.status, from: existingRow.section, to: "today")
                    }
                }
            } else {
                var projectID: SQLValue = .null
                if let name = suggestion.project {
                    let ids = try connection.rows(
                        "SELECT id FROM projects WHERE lower(name) = lower(?) AND status IN ('active', 'on_hold') LIMIT 1",
                        [.text(name)]
                    ) { $0.int(0) }
                    if let id = ids.first { projectID = .int(id) }
                }
                var detail = "From \(suggestion.origin)."
                if !suggestion.reason.isEmpty { detail += " \"\(String(suggestion.reason.prefix(400)))\"" }
                if let link = suggestion.url { detail += " \(link.absoluteString)" }
                try connection.run(
                    """
                    INSERT INTO tasks (title, description, project_id, status, priority, due_date, section, context, is_focus)
                    VALUES (?, ?, ?, 'todo', ?, ?, ?, 'woozy-todo', 0)
                    """,
                    [.text(title), .text(detail), projectID, .text(Self.priorityName(suggestion.priority)),
                     SQLValue(suggestion.dueDate), .text(toToday ? "today" : "this_week")]
                )
                taskID = connection.lastInsertRowID
                try writeLog(connection, taskID: taskID, action: "created", from: nil, to: "todo",
                             note: "Accepted triage suggestion #\(suggestionID) from the Woozy Todo panel by explicit user action.")
                // He chose Later, so a date that's already here doesn't overrule him today.
                if !toToday, (dueDays(suggestion.dueDate, now: Date()) ?? 1) <= 0 { try writeKeptOut(connection, taskID: taskID, status: "todo") }
            }
            try connection.run(
                "UPDATE automation_intake SET state = 'promoted', linked_task_id = ? WHERE id = ? AND state = 'new'",
                [.int(taskID), .int(suggestionID)]
            )
            return taskID
        }
    }

    /// Dismisses a suggestion for good; triage never recreates dismissed rows.
    public func dismiss(suggestionID: Int64) throws {
        let connection = try connect(readOnly: false)
        try connection.transaction {
            try connection.run(
                "UPDATE automation_intake SET state = 'dismissed' WHERE id = ? AND source = 'triage' AND state = 'new'",
                [.int(suggestionID)]
            )
            guard connection.changes == 1 else { throw TodoError.suggestionGone }
        }
    }

    // MARK: Helpers

    public static func cleanTitle(_ raw: String) -> String {
        let collapsed = raw.split(whereSeparator: \.isNewline).joined(separator: " ")
        return String(collapsed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
    }

    static func priorityName(_ score: Int) -> String {
        score >= 70 ? "high" : (score >= 40 ? "medium" : "low")
    }

    /// The same title, or one slip of the keyboard away from it (docs/TODO-PANEL.md, Near-duplicate titles).
    func duplicateOpenTask(_ connection: SQLiteConnection, title: String) throws -> Int64? {
        try connection.rows("SELECT id, title FROM tasks WHERE status IN \(Self.openStatuses) ORDER BY id") {
            (id: $0.int(0), title: $0.text(1) ?? "")
        }.first { titlesAreNearDuplicates($0.title, title) }?.id
    }

    func taskStatus(_ connection: SQLiteConnection, taskID: Int64) throws -> String? {
        try connection.rows("SELECT status FROM tasks WHERE id = ?", [.int(taskID)]) { $0.text(0) }.first ?? nil
    }

    private func setSection(_ connection: SQLiteConnection, taskID: Int64, status: String, from: String?, to: String) throws {
        try writeLog(connection, taskID: taskID, action: "section_changed", from: status, to: status,
                     note: "Section \(from ?? "none") to \(to) from the Woozy Todo panel by explicit user action.")
        try connection.run("UPDATE tasks SET section = ?, updated_at = datetime('now') WHERE id = ?", [.text(to), .int(taskID)])
    }

    func writeLog(_ connection: SQLiteConnection, taskID: Int64, action: String, from: String?, to: String?,
                          note: String, createdAt: Date? = nil) throws {
        if let createdAt {
            let formatter = Formatters.date("yyyy-MM-dd HH:mm:ss", locale: "en_US_POSIX", timeZone: TimeZone(identifier: "UTC"), gregorian: false)
            try connection.run(
                "INSERT INTO task_logs (task_id, action, from_status, to_status, note, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                [.int(taskID), .text(action), SQLValue(from), SQLValue(to), .text(note), .text(formatter.string(from: createdAt))]
            )
        } else {
            try connection.run(
                "INSERT INTO task_logs (task_id, action, from_status, to_status, note) VALUES (?, ?, ?, ?, ?)",
                [.int(taskID), .text(action), SQLValue(from), SQLValue(to), .text(note)]
            )
        }
    }
}

/// What a completion did: the status the task had, and the subtasks that went with it.
public struct Completion: Equatable, Sendable {
    public let previousStatus: String
    public let subtasks: [CompletedSubtask]
    public init(previousStatus: String, subtasks: [CompletedSubtask] = []) {
        self.previousStatus = previousStatus
        self.subtasks = subtasks
    }
}

/// A subtask completed with its parent, and the status to give it back on undo.
public struct CompletedSubtask: Equatable, Sendable {
    public let id: Int64
    public let previousStatus: String
    public init(id: Int64, previousStatus: String) {
        self.id = id
        self.previousStatus = previousStatus
    }
}
