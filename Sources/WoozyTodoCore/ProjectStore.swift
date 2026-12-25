// Projects, steps and their links on the task database, for Woozy Mail's Tasks screen, Today list and Make task: reads, writes that each run in one transaction with task_logs rows and return a change id, and Undo from before/after row images kept in memory.
import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

/// A refusal in one plain sentence, the same words Woozy Mail's own store used. Nothing was written.
public struct ProjectStoreError: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// One project as the Tasks screen lists it. `status` is the stored word (active, on_hold, done, archived).
public struct StoreProject: Equatable, Sendable {
    public var id: Int64
    public var name: String
    public var icon: String?
    public var color: String?
    public var status: String
    public var openCount = 0
    public var doneCount = 0
    public var nowTitle: String?
    public var canStartCount = 0
}

/// One task, in a project or not. `after` holds the ids it waits on that exist, never itself.
public struct StoreStep: Equatable, Sendable {
    public var id: Int64
    public var title: String
    public var status: String
    public var priority: String
    public var dueDate: String?
    public var dueTime: String?
    public var sortOrder: Int
    public var after: [Int64]
    public var isIdea: Bool
    public var projectID: Int64?
    public var description: String?
}

/// Complete hydrated task record matching every field needed by the bridge's `TodoTask` wire schema.
public struct StoreFullTask: Equatable, Sendable {
    public var id: Int64
    public var title: String
    public var status: String
    public var priority: String
    public var dueDate: String?
    public var dueTime: String?
    public var projectID: Int64?
    public var projectName: String?
    public var section: String?
    public var estimatedMinutes: Int?
    public var recurring: String?
    public var description: String?
    public var stickyNote: String?
}

/// An open task with no day, and how long it has been left alone.
public struct StoreUndatedTask: Equatable, Sendable {
    public var id: Int64
    public var title: String
    public var projectName: String?
    public var section: String?
    public var estimatedMinutes: Int?
    /// Whole Sydney days since it last changed; nil when its stamp can't be read.
    public var untouchedDays: Int?
}

public struct StoreExternalStep: Equatable, Sendable {
    public var id: Int64
    public var title: String
    public var status: String
    public var projectName: String?
}

public struct StoreProjectDetail: Equatable, Sendable {
    public var project: StoreProject
    public var steps: [StoreStep]
    public var external: [StoreExternalStep]
}

/// One consistent read of every visible project, its steps and external links, and loose open tasks, from a single SQLite read transaction.
public struct StoreProjectsSnapshot: Equatable, Sendable {
    public let projects: [StoreProject]
    public let details: [Int64: StoreProjectDetail]
    public let loose: [StoreStep]
    public let fingerprint: String

    public init(projects: [StoreProject], details: [Int64: StoreProjectDetail], loose: [StoreStep], fingerprint: String) {
        self.projects = projects
        self.details = details
        self.loose = loose
        self.fingerprint = fingerprint
    }
}

/// What a write gave back, and its change id for Undo (nil when it changed nothing).
public struct StoreWrite<Value: Sendable>: Sendable {
    public var value: Value
    public var changeID: String?
}

/// Woozy Mail's door onto the task database the to-do bar uses. Every write is one BEGIN IMMEDIATE transaction that also writes a
/// task_logs row for each task it changes, the way the bar's own writes do. Undo keeps, per change, every touched tasks row, projects
/// row and task's dependency set as it was before and after; it refuses when any of them is no longer as the change left it. The last
/// `undoLimit` changes are kept in memory only, so a change from before the app last started can't be undone.
public final class ProjectStore: @unchecked Sendable {
    public static let undoLimit = 50
    /// tasks.context on what Woozy Mail adds.
    public static let writerName = "woozy-mail"
    static let undoneAction = "change_undone"

    public let database: TodoDatabase
    private let lock = NSLock()
    private var changes: [String: RecordedChange] = [:]
    private var changeOrder: [String] = []
    private var counter = 0
    private let session = String(UUID().uuidString.prefix(6)).lowercased()

    public init(database: TodoDatabase) {
        self.database = database
    }

    static let noTask = ProjectStoreError("That task isn't there any more. Refresh and try again.")
    static let noProject = ProjectStoreError("That project isn't there any more. Refresh and try again.")
    static let openStatuses: Set<String> = ["todo", "in_progress"]
    static let projectStatuses = ["active", "on_hold", "done", "archived"]

    // MARK: Reading

    public func projects(includeArchived: Bool) throws -> [StoreProject] {
        try reading { connection in
            try Self.summaries(connection).filter { includeArchived || $0.status != "archived" }.sorted { a, b in
                let rank = { (status: String) in Self.projectStatuses.firstIndex(of: status) ?? 0 }
                return (rank(a.status), a.name.lowercased(), a.id) < (rank(b.status), b.name.lowercased(), b.id)
            }
        }
    }

    public func project(id: Int64) throws -> StoreProjectDetail {
        try reading { connection in
            let deps = try Self.projectDependencies(connection, projectID: id)
            guard let project = try Self.summaries(connection, only: id, graph: deps.graph, statusByID: deps.statusByID).first else { throw Self.noProject }
            let steps = try Self.steps(connection, where: "t.project_id = ?", [.int(id)], graph: deps.graph, existingDeps: deps.existing)
            let inside = Set(steps.map(\.id))
            let outside = Set(steps.flatMap(\.after)).subtracting(inside).sorted()
            let external = try Self.externalSteps(connection, ids: outside)
            return StoreProjectDetail(project: project, steps: steps, external: external)
        }
    }

    /// Single-transaction batch read of all visible projects, all project details, and loose tasks, with the DB fingerprint captured at read start.
    public func snapshot(includeArchived: Bool = false) throws -> StoreProjectsSnapshot {
        try reading { connection in
            let fp = database.fingerprint()
            let graph = try Self.graph(connection)
            let depStatuses = try Self.dependencyStatuses(connection)
            let existingDeps = Set(depStatuses.keys)
            let projects = try Self.summaries(connection, graph: graph, statusByID: depStatuses)
                .filter { includeArchived || $0.status != "archived" }
                .sorted { a, b in
                    let rank = { (status: String) in Self.projectStatuses.firstIndex(of: status) ?? 0 }
                    return (rank(a.status), a.name.lowercased(), a.id) < (rank(b.status), b.name.lowercased(), b.id)
                }

            let allProjectSteps: [StoreStep]
            if projects.isEmpty {
                allProjectSteps = []
            } else if includeArchived {
                allProjectSteps = try Self.steps(connection, where: "t.project_id IS NOT NULL", graph: graph, existingDeps: existingDeps)
            } else {
                allProjectSteps = try Self.steps(
                    connection,
                    where: "t.project_id IN (SELECT id FROM projects WHERE status != 'archived')",
                    graph: graph,
                    existingDeps: existingDeps
                )
            }
            let stepsByProject = Dictionary(grouping: allProjectSteps, by: { $0.projectID! })

            var outsideByProject: [Int64: [Int64]] = [:]
            var allOutside: Set<Int64> = []
            for project in projects {
                let steps = stepsByProject[project.id] ?? []
                let inside = Set(steps.map(\.id))
                let outside = Set(steps.flatMap(\.after)).subtracting(inside).sorted()
                outsideByProject[project.id] = outside
                allOutside.formUnion(outside)
            }
            let externalByID = Dictionary(
                uniqueKeysWithValues: try Self.externalSteps(connection, ids: allOutside.sorted()).map { ($0.id, $0) }
            )

            var details: [Int64: StoreProjectDetail] = [:]
            details.reserveCapacity(projects.count)
            for project in projects {
                let steps = stepsByProject[project.id] ?? []
                let external = (outsideByProject[project.id] ?? []).compactMap { externalByID[$0] }
                details[project.id] = StoreProjectDetail(project: project, steps: steps, external: external)
            }

            let loose = try Self.steps(connection, where: """
                t.project_id IS NULL AND t.status IN ('todo', 'in_progress')
                AND NOT EXISTS (SELECT 1 FROM tasks parent WHERE parent.id = t.parent_id AND parent.id != t.id AND parent.status IN ('todo', 'in_progress'))
                """, graph: graph, existingDeps: existingDeps)

            return StoreProjectsSnapshot(projects: projects, details: details, loose: loose, fingerprint: fp)
        }
    }

    /// Open tasks in no project, leaving out subtasks of an open task (they belong to it).
    public func looseTasks() throws -> [StoreStep] {
        try reading { connection in
            try Self.steps(connection, where: """
                t.project_id IS NULL AND t.status IN ('todo', 'in_progress')
                AND NOT EXISTS (SELECT 1 FROM tasks parent WHERE parent.id = t.parent_id AND parent.id != t.id AND parent.status IN ('todo', 'in_progress'))
                """)
        }
    }

    /// Every project and every task, for the read-only export.
    public func everything() throws -> (projects: [StoreProject], steps: [StoreStep]) {
        try reading { connection in
            (try Self.summaries(connection).sorted { $0.id < $1.id }, try Self.steps(connection, where: "1"))
        }
    }

    /// The names of the active projects, for Make task's picker.
    public func activeProjectNames() throws -> [String] {
        try reading { connection in
            try connection.rows("SELECT name FROM projects WHERE status = 'active'") { $0.text(0) ?? "" }
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.sorted()
        }
    }

    /// The bar's Today lane, worked out by the bar's own Today query, so the two lists can't disagree.
    public func today(now: Date = Date()) throws -> [TodoTask] {
        try SQLiteConnection.retryingBusy(budgetMilliseconds: database.busyTimeoutMilliseconds) { try database.loadTodayTasks(now: now) }
    }

    /// Open tasks nobody has started that have no day, aren't pinned to Today or kept as ideas, and aren't held up, repeating, or tied to a
    /// parent or subtask, with the whole days since each last changed. How many days makes a pile is the caller's rule.
    public func undatedTasks(now: Date = Date()) throws -> [StoreUndatedTask] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        let formatter = Formatters.date("yyyy-MM-dd HH:mm:ss", locale: "en_US_POSIX", timeZone: TimeZone(identifier: "UTC"), gregorian: false)
        let today = calendar.startOfDay(for: now)
        return try reading { connection in
            try connection.rows(
                """
                SELECT t.id, t.title, p.name, t.section, t.estimated_minutes, COALESCE(t.updated_at, t.created_at)
                FROM tasks t
                LEFT JOIN projects p ON p.id = t.project_id
                WHERE t.status = 'todo' AND COALESCE(t.due_date, '') = '' AND COALESCE(t.section, '') NOT IN ('today', 'someday')
                  AND TRIM(COALESCE(t.recurring, '')) = '' AND TRIM(COALESCE(t.blocked_reason, '')) = '' AND t.parent_id IS NULL
                  AND COALESCE(p.status, 'active') != 'archived'
                  AND NOT EXISTS (SELECT 1 FROM tasks child WHERE child.parent_id = t.id AND child.status IN ('todo', 'in_progress'))
                  AND NOT EXISTS (SELECT 1 FROM task_dependencies d JOIN tasks earlier ON earlier.id = d.dependency_task_id
                                  WHERE d.task_id = t.id AND earlier.status IN ('todo', 'in_progress'))
                ORDER BY COALESCE(t.sort_order, 0), t.id
                """
            ) { row in
                let touched = row.text(5).flatMap { formatter.date(from: String($0.prefix(19))) }
                return StoreUndatedTask(
                    id: row.int(0), title: row.text(1) ?? "", projectName: row.text(2), section: row.text(3),
                    estimatedMinutes: row.isNull(4) ? nil : Int(row.int(4)),
                    untouchedDays: touched.flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: today).day }.map { max(0, $0) }
                )
            }
        }
    }

    /// Reads one hydrated task record (all bridge TodoTask fields including project name and sticky note), or nil if absent.
    public func fullTask(id: Int64) throws -> StoreFullTask? {
        try reading { connection in
            let stickies = try database.taskStickies(connection)
            return try connection.rows(
                """
                SELECT t.id, t.title, t.status, t.priority, t.due_date, t.due_time, t.project_id, p.name,
                       t.section, t.estimated_minutes, t.recurring, t.description
                FROM tasks t
                LEFT JOIN projects p ON p.id = t.project_id
                WHERE t.id = ?
                """,
                [.int(id)]
            ) { row in
                let taskID = row.int(0)
                return StoreFullTask(
                    id: taskID,
                    title: row.text(1) ?? "",
                    status: row.text(2) ?? "todo",
                    priority: row.text(3) ?? "medium",
                    dueDate: row.text(4),
                    dueTime: row.text(5),
                    projectID: row.isNull(6) ? nil : row.int(6),
                    projectName: row.text(7),
                    section: row.text(8),
                    estimatedMinutes: row.isNull(9) ? nil : Int(row.int(9)),
                    recurring: row.text(10),
                    description: row.text(11),
                    stickyNote: stickies[taskID]
                )
            }.first
        }
    }

    /// Reads all tasks with full bridge metadata, optionally filtering completed/skipped tasks or by project.
    public func allFullTasks(includeDone: Bool, projectID: Int64? = nil) throws -> [StoreFullTask] {
        try reading { connection in
            let stickies = try database.taskStickies(connection)
            var clauses: [String] = []
            var values: [SQLValue] = []
            if !includeDone {
                clauses.append("t.status IN ('todo', 'in_progress')")
            } else {
                clauses.append("t.status != 'skipped'")
            }
            if let projectID {
                clauses.append("t.project_id = ?")
                values.append(.int(projectID))
            }
            let whereClause = clauses.isEmpty ? "1" : clauses.joined(separator: " AND ")
            return try connection.rows(
                """
                SELECT t.id, t.title, t.status, t.priority, t.due_date, t.due_time, t.project_id, p.name,
                       t.section, t.estimated_minutes, t.recurring, t.description
                FROM tasks t
                LEFT JOIN projects p ON p.id = t.project_id
                WHERE \(whereClause)
                ORDER BY COALESCE(t.due_date, '9999-99-99'), COALESCE(t.sort_order, 0), t.id
                """,
                values
            ) { row in
                let taskID = row.int(0)
                return StoreFullTask(
                    id: taskID,
                    title: row.text(1) ?? "",
                    status: row.text(2) ?? "todo",
                    priority: row.text(3) ?? "medium",
                    dueDate: row.text(4),
                    dueTime: row.text(5),
                    projectID: row.isNull(6) ? nil : row.int(6),
                    projectName: row.text(7),
                    section: row.text(8),
                    estimatedMinutes: row.isNull(9) ? nil : Int(row.int(9)),
                    recurring: row.text(10),
                    description: row.text(11),
                    stickyNote: stickies[taskID]
                )
            }
        }
    }

    // MARK: Writing projects

    public func createProject(name rawName: String, icon: String?, color: String?, fromTask: Int64?) throws -> StoreWrite<StoreProject> {
        let made = try write { connection, change -> StoreProject in
            var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            var task: (status: String, section: String?)?
            if let fromTask {
                guard let row = try connection.rows("SELECT title, status, section FROM tasks WHERE id = ?", [.int(fromTask)], {
                    (title: $0.text(0) ?? "", status: $0.text(1) ?? "todo", section: $0.text(2))
                }).first else { throw Self.noTask }
                if name.isEmpty { name = row.title.trimmingCharacters(in: .whitespacesAndNewlines) }
                task = (row.status, row.section)
            }
            guard !name.isEmpty else { throw ProjectStoreError("A project needs a name.") }
            try Self.checkName(connection, name, except: nil)
            try connection.run("INSERT INTO projects (name, type, color, icon, status) VALUES (?, 'personal', COALESCE(?, '#3b82f6'), ?, 'active')",
                               [.text(name), SQLValue(color), SQLValue(icon)])
            let projectID = connection.lastInsertRowID
            change.newProject(projectID)
            if let fromTask, let task {
                // The task becomes the project's goal; its open subtasks move in as steps it waits on.
                let children = try connection.rows("SELECT id, status FROM tasks WHERE parent_id = ? AND id != ? AND status IN ('todo', 'in_progress') ORDER BY id",
                                                   [.int(fromTask), .int(fromTask)]) { (id: $0.int(0), status: $0.text(1) ?? "todo") }
                try change.links(of: fromTask)
                for child in children {
                    try change.task(child.id)
                    try connection.run("UPDATE tasks SET project_id = ?, parent_id = NULL, updated_at = datetime('now') WHERE id = ?",
                                       [.int(projectID), .int(child.id)])
                    try connection.run("INSERT OR IGNORE INTO task_dependencies (task_id, dependency_task_id) VALUES (?, ?)", [.int(fromTask), .int(child.id)])
                    try database.writeLog(connection, taskID: child.id, action: "project_changed", from: child.status, to: child.status,
                                          note: "Moved into the new project \(name) as a step of #\(fromTask), from Woozy Mail by explicit user action.")
                }
                try change.task(fromTask)
                let section = task.section == "someday" ? "this_week" : task.section
                try connection.run("UPDATE tasks SET project_id = ?, section = ?, updated_at = datetime('now') WHERE id = ?",
                                   [.int(projectID), SQLValue(section), .int(fromTask)])
                try database.writeLog(connection, taskID: fromTask, action: "project_changed", from: task.status, to: task.status,
                                      note: "Made into the project \(name), from Woozy Mail by explicit user action.")
            }
            guard let summary = try Self.summaries(connection, only: projectID).first else { throw Self.noProject }
            return summary
        }
        return StoreWrite(value: made.value, changeID: made.changeID)
    }

    /// Only the fields given change. A value equal to what is there already changes nothing.
    public func updateProject(id: Int64, name: String?, icon: String?, color: String?, status: String?) throws -> String? {
        try write { connection, change in
            guard let row = try connection.rows("SELECT name, icon, color, status FROM projects WHERE id = ?", [.int(id)], {
                (name: $0.text(0) ?? "", icon: $0.text(1), color: $0.text(2), status: $0.text(3) ?? "active")
            }).first else { throw Self.noProject }
            var sets: [String] = []
            var values: [SQLValue] = []
            if let name {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw ProjectStoreError("A project needs a name.") }
                try Self.checkName(connection, trimmed, except: id)
                if trimmed != row.name { sets.append("name = ?"); values.append(.text(trimmed)) }
            }
            if let icon, icon != row.icon { sets.append("icon = ?"); values.append(.text(icon)) }
            if let color, color != row.color { sets.append("color = ?"); values.append(.text(color)) }
            if let status, status != row.status {
                guard Self.projectStatuses.contains(status) else { throw ProjectStoreError("A project's status is active, on hold, done or archived.") }
                sets.append("status = ?"); values.append(.text(status))
            }
            guard !sets.isEmpty else { return }
            try change.project(id)
            try connection.run("UPDATE projects SET \(sets.joined(separator: ", ")), updated_at = datetime('now') WHERE id = ?", values + [.int(id)])
        }.changeID
    }

    /// "Not a project": its open tasks go back to the plain list (links kept, ideas placed), and the project is archived.
    public func dissolveProject(id: Int64) throws -> String? {
        try write { connection, change in
            guard let status = try connection.rows("SELECT status FROM projects WHERE id = ?", [.int(id)], { $0.text(0) }).first else { throw Self.noProject }
            let open = try connection.rows("SELECT id, status, section FROM tasks WHERE project_id = ? AND status IN ('todo', 'in_progress') ORDER BY id",
                                           [.int(id)]) { (id: $0.int(0), status: $0.text(1) ?? "todo", section: $0.text(2)) }
            for task in open {
                try change.task(task.id)
                try connection.run("UPDATE tasks SET project_id = NULL, section = ?, updated_at = datetime('now') WHERE id = ?",
                                   [SQLValue(task.section == "someday" ? "this_week" : task.section), .int(task.id)])
                try database.writeLog(connection, taskID: task.id, action: "project_changed", from: task.status, to: task.status,
                                      note: "Its project #\(id) was made not a project, so it is back on the plain list, from Woozy Mail by explicit user action.")
            }
            if status != "archived" {
                try change.project(id)
                try connection.run("UPDATE projects SET status = 'archived', updated_at = datetime('now') WHERE id = ?", [.int(id)])
            }
        }.changeID
    }

    // MARK: Writing steps

    /// A new step in this_week, or in the project's ideas (someday), waiting on `after`.
    public func addStep(projectID: Int64?, title rawTitle: String, after: [Int64], idea: Bool) throws -> StoreWrite<Int64> {
        let made = try write { connection, change -> Int64 in
            let title = TodoDatabase.cleanTitle(rawTitle)
            guard !title.isEmpty else { throw ProjectStoreError("A step needs a title.") }
            if let projectID { try Self.requireProject(connection, projectID) }
            for other in after { try Self.requireTask(connection, other) }
            let id = try insertTask(connection, change: change, title: title, projectID: projectID, section: idea ? "someday" : "this_week",
                                    note: "Added as a step from Woozy Mail by explicit user action.")
            try change.links(of: id)
            for other in Set(after).sorted() where other != id {
                try connection.run("INSERT OR IGNORE INTO task_dependencies (task_id, dependency_task_id) VALUES (?, ?)", [.int(id), .int(other)])
            }
            return id
        }
        return StoreWrite(value: made.value, changeID: made.changeID)
    }

    public func moveTask(id: Int64, toProject projectID: Int64?) throws -> String? {
        try write { connection, change in
            guard let row = try connection.rows("SELECT status, section, project_id FROM tasks WHERE id = ?", [.int(id)], {
                (status: $0.text(0) ?? "todo", section: $0.text(1), project: $0.isNull(2) ? nil : $0.int(2))
            }).first else { throw Self.noTask }
            if let projectID { try Self.requireProject(connection, projectID) }
            // Out of every project an idea has nowhere to wait, so it goes on the plain list.
            let section = projectID == nil && row.section == "someday" ? "this_week" : row.section
            guard row.project != projectID || section != row.section else { return }
            try change.task(id)
            try connection.run("UPDATE tasks SET project_id = ?, section = ?, updated_at = datetime('now') WHERE id = ?",
                               [projectID.map { .int($0) } ?? .null, SQLValue(section), .int(id)])
            try database.writeLog(connection, taskID: id, action: "project_changed", from: row.status, to: row.status,
                                  note: (projectID.map { "Moved to project #\($0)" } ?? "Taken out of its project") + ", from Woozy Mail by explicit user action.")
        }.changeID
    }

    /// `task` waits on `after`. Refuses a self link, an unknown id and a loop; a link already there changes nothing.
    public func addDependency(task: Int64, after: Int64) throws -> String? {
        try write { connection, change in
            guard task != after else { throw ProjectStoreError("A step can't wait on itself.") }
            guard let waiting = try Self.title(connection, task), let other = try Self.title(connection, after) else { throw Self.noTask }
            var graph = try Self.graph(connection)
            guard !(graph[task] ?? []).contains(after) else { return }
            if Self.reaches(after, task, in: graph) { throw Self.loop(other, waiting) }
            graph[task, default: []].insert(after)
            try change.links(of: task)
            try connection.run("INSERT INTO task_dependencies (task_id, dependency_task_id) VALUES (?, ?)", [.int(task), .int(after)])
            let status = try database.taskStatus(connection, taskID: task) ?? "todo"
            try database.writeLog(connection, taskID: task, action: "dependency_added", from: status, to: status,
                                  note: "Now waits on #\(after), from Woozy Mail by explicit user action.")
        }.changeID
    }

    public func removeDependency(task: Int64, after: Int64) throws -> String? {
        try write { connection, change in
            try Self.requireTask(connection, task)
            guard try Self.graph(connection)[task]?.contains(after) == true else { return }
            try change.links(of: task)
            try connection.run("DELETE FROM task_dependencies WHERE task_id = ? AND dependency_task_id = ?", [.int(task), .int(after)])
            let status = try database.taskStatus(connection, taskID: task) ?? "todo"
            try database.writeLog(connection, taskID: task, action: "dependency_removed", from: status, to: status,
                                  note: "No longer waits on #\(after), from Woozy Mail by explicit user action.")
        }.changeID
    }

    /// todo, in_progress or done. Done on an open task goes through the bar's completion: its open subtasks with it, and the next
    /// repeat put in place for a repeating task.
    public func setStatus(task: Int64, status: String, now: Date = Date()) throws -> String? {
        guard status != "skipped" else { throw ProjectStoreError("Skipping a step isn't something Woozy Mail does.") }
        guard ["todo", "in_progress", "done"].contains(status) else { throw ProjectStoreError("A step is to do, doing now or done.") }
        return try write { connection, change in
            guard let current = try database.taskStatus(connection, taskID: task) else { throw Self.noTask }
            guard current != status else { return }
            try change.task(task)
            if status == "done" {
                guard Self.openStatuses.contains(current) else {
                    try database.markDone(connection, taskID: task, from: current, note: "Marked done from Woozy Mail by explicit user action.")
                    return
                }
                let children = try database.openSubtasks(connection, of: task)
                for child in children { try change.task(child.id) }
                let highest = try Self.highestTaskID(connection)
                try database.markDone(connection, taskID: task, from: current, note: "Completed from Woozy Mail by explicit user action.")
                for child in children {
                    try database.markDone(connection, taskID: child.id, from: child.previousStatus,
                                          note: "Completed with its parent #\(task) from Woozy Mail by explicit user action.")
                }
                try database.rollOver(connection, taskID: task, now: now)
                for child in children { try database.rollOver(connection, taskID: child.id, now: now) }
                for made in try connection.rows("SELECT id FROM tasks WHERE id > ?", [.int(highest)], { $0.int(0) }) { change.newTask(made, repeat: true) }
            } else {
                let reopened = current == "done" || current == "skipped"
                try connection.run(
                    reopened ? "UPDATE tasks SET status = ?, completed_at = NULL, completed_by = NULL, updated_at = datetime('now') WHERE id = ?"
                        : "UPDATE tasks SET status = ?, updated_at = datetime('now') WHERE id = ?", [.text(status), .int(task)])
                try database.writeLog(connection, taskID: task, action: reopened ? "uncompleted" : "status_changed", from: current, to: status,
                                      note: "Set to \(status == "in_progress" ? "doing now" : "to do") from Woozy Mail by explicit user action.")
            }
        }.changeID
    }

    /// Places an idea on the tree (this_week) or makes a step an idea (someday). A step not in someday is already placed.
    public func setIdea(task: Int64, idea: Bool) throws -> String? {
        try write { connection, change in
            guard let row = try connection.rows("SELECT status, section FROM tasks WHERE id = ?", [.int(task)], {
                (status: $0.text(0) ?? "todo", section: $0.text(1))
            }).first else { throw Self.noTask }
            let section = idea ? "someday" : (row.section == "someday" ? "this_week" : row.section)
            guard section != row.section else { return }
            try change.task(task)
            try connection.run("UPDATE tasks SET section = ?, updated_at = datetime('now') WHERE id = ?", [SQLValue(section), .int(task)])
            try database.writeLog(connection, taskID: task, action: "section_changed", from: row.status, to: row.status,
                                  note: "Section \(row.section ?? "none") to \(section ?? "none") from Woozy Mail by explicit user action.")
        }.changeID
    }

    public func rename(task: Int64, title rawTitle: String) throws -> String? {
        try write { connection, change in
            let title = TodoDatabase.cleanTitle(rawTitle)
            guard !title.isEmpty else { throw ProjectStoreError("A step needs a title.") }
            guard let old = try Self.title(connection, task) else { throw Self.noTask }
            guard old != title else { return }
            try change.task(task)
            try connection.run("UPDATE tasks SET title = ?, updated_at = datetime('now') WHERE id = ?", [.text(title), .int(task)])
            let status = try database.taskStatus(connection, taskID: task) ?? "todo"
            try database.writeLog(connection, taskID: task, action: "renamed", from: status, to: status,
                                  note: "Renamed from \"\(String(old.prefix(200)))\" in Woozy Mail by explicit user action.")
        }.changeID
    }

    /// A task's due day (`yyyy-MM-dd`), or none with nil, which clears the time as well. Setting a day leaves the time alone unless `dueTimeUpdate` or `clearsTime` says otherwise.
    public func setDue(task: Int64, day: String?, dueTimeUpdate: (present: Bool, value: String?) = (false, nil),
                       section: String? = nil, clearsTime: Bool = false) throws -> String? {
        try write { connection, change in
            if let day, !Self.isDay(day) { throw ProjectStoreError("A due date must be a real day, like 2026-12-09.") }
            if let section, !Self.writableSections.contains(section) { throw ProjectStoreError("That isn't a section the list has.") }
            guard let row = try connection.rows("SELECT due_date, due_time, recurring, status, section FROM tasks WHERE id = ?", [.int(task)], {
                (due: $0.text(0), time: $0.text(1), repeats: $0.text(2) ?? "", status: $0.text(3) ?? "todo", section: $0.text(4))
            }).first else { throw Self.noTask }
            if day == nil, !row.repeats.trimmingCharacters(in: .whitespaces).isEmpty {
                throw ProjectStoreError("A repeating task needs a due date. Pick another day, or stop the repeat first.")
            }
            let moves = section != nil && section != row.section
            let targetTime: String?
            if day == nil || clearsTime {
                targetTime = nil
            } else if dueTimeUpdate.present {
                targetTime = dueTimeUpdate.value
            } else {
                targetTime = row.time
            }
            let timeChanges = targetTime != row.time
            guard (row.due ?? "") != (day ?? "") || timeChanges || moves else { return }
            try change.task(task)
            if let day {
                try connection.run("UPDATE tasks SET due_date = ?, due_time = ?, updated_at = datetime('now') WHERE id = ?",
                                   [.text(day), SQLValue(targetTime), .int(task)])
            } else {
                try connection.run("UPDATE tasks SET due_date = NULL, due_time = NULL, updated_at = datetime('now') WHERE id = ?", [.int(task)])
            }
            if moves, let section {
                try connection.run("UPDATE tasks SET section = ? WHERE id = ?", [.text(section), .int(task)])
            }
            try database.writeLog(connection, taskID: task, action: "metadata_updated", from: row.status, to: row.status,
                                  note: day.map { "Due date set to \($0) in Woozy Mail by explicit user action." }
                                      ?? "Due date cleared in Woozy Mail by explicit user action.")
        }.changeID
    }

    /// Valid task priority values in SQLite.
    static let validPriorities: Set<String> = ["critical", "high", "medium", "low"]

    /// Explicitly soft-archives a task (`status = 'skipped'`) with full Undo recording; never deletes the row.
    public func softArchiveTask(id: Int64) throws -> String? {
        try write { connection, change in
            guard let current = try database.taskStatus(connection, taskID: id) else { throw Self.noTask }
            guard current != "skipped" else { return }
            try change.task(id)
            try connection.run("UPDATE tasks SET status = 'skipped', updated_at = datetime('now') WHERE id = ?", [.int(id)])
            try database.writeLog(connection, taskID: id, action: "soft_archived", from: current, to: "skipped",
                                  note: "Soft-archived from Woozy Mail by explicit user action.")
        }.changeID
    }

    /// Updates a task's priority in one undoable transaction.
    public func setPriority(task: Int64, priority: String) throws -> String? {
        guard Self.validPriorities.contains(priority) else {
            throw ProjectStoreError("Priority must be critical, high, medium, or low.")
        }
        return try write { connection, change in
            guard let row = try connection.rows("SELECT priority, status FROM tasks WHERE id = ?", [.int(task)], {
                (priority: $0.text(0) ?? "medium", status: $0.text(1) ?? "todo")
            }).first else { throw Self.noTask }
            guard row.priority != priority else { return }
            try change.task(task)
            try connection.run("UPDATE tasks SET priority = ?, updated_at = datetime('now') WHERE id = ?", [.text(priority), .int(task)])
            try database.writeLog(connection, taskID: task, action: "metadata_updated", from: row.status, to: row.status,
                                  note: "Priority set to \(priority) from Woozy Mail by explicit user action.")
        }.changeID
    }

    /// Updates one or more rich fields on an existing task in a single undoable transaction.
    public func updateTask(
        id: Int64,
        title: String? = nil,
        status: String? = nil,
        priority: String? = nil,
        dueDateUpdate: (present: Bool, value: String?) = (false, nil),
        dueTimeUpdate: (present: Bool, value: String?) = (false, nil),
        sectionUpdate: (present: Bool, value: String?) = (false, nil),
        projectIDUpdate: (present: Bool, value: Int64?) = (false, nil),
        isIdea: Bool? = nil,
        descriptionUpdate: (present: Bool, value: String?) = (false, nil),
        recurringUpdate: (present: Bool, value: String?) = (false, nil),
        estimatedMinutesUpdate: (present: Bool, value: Int?) = (false, nil),
        now: Date = Date()
    ) throws -> String? {
        if let priority, !Self.validPriorities.contains(priority) {
            throw ProjectStoreError("Priority must be critical, high, medium, or low.")
        }
        if let status {
            guard status != "skipped" else { throw ProjectStoreError("Skipping a step isn't something Woozy Mail does.") }
            guard ["todo", "in_progress", "done"].contains(status) else { throw ProjectStoreError("A step is to do, doing now or done.") }
        }
        if dueDateUpdate.present, let day = dueDateUpdate.value, !Self.isDay(day) {
            throw ProjectStoreError("A due date must be a real day, like 2026-12-09.")
        }
        if sectionUpdate.present, let sec = sectionUpdate.value, !Self.writableSections.contains(sec) {
            throw ProjectStoreError("That isn't a section the list has.")
        }

        return try write { connection, change in
            let existingRows = try connection.rows(
                "SELECT title, status, priority, due_date, due_time, section, project_id, description, recurring, estimated_minutes FROM tasks WHERE id = ?",
                [.int(id)]
            ) { (
                title: $0.text(0) ?? "",
                status: $0.text(1) ?? "todo",
                priority: $0.text(2) ?? "medium",
                dueDate: $0.text(3),
                dueTime: $0.text(4),
                section: $0.text(5),
                projectID: $0.isNull(6) ? nil : $0.int(6),
                description: $0.text(7),
                recurring: $0.text(8),
                estimatedMinutes: $0.isNull(9) ? nil : Int($0.int(9))
            ) }
            guard let row = existingRows.first else { throw Self.noTask }

            if let projectID = projectIDUpdate.value { try Self.requireProject(connection, projectID) }

            var sets: [String] = []
            var values: [SQLValue] = []

            if let title {
                let clean = TodoDatabase.cleanTitle(title)
                guard !clean.isEmpty else { throw ProjectStoreError("A task needs a title.") }
                if clean != row.title { sets.append("title = ?"); values.append(.text(clean)) }
            }
            if let priority, priority != row.priority {
                sets.append("priority = ?"); values.append(.text(priority))
            }

            let effectiveDueDate = dueDateUpdate.present ? dueDateUpdate.value : row.dueDate
            let effectiveRecurring = recurringUpdate.present ? recurringUpdate.value : row.recurring
            if dueDateUpdate.present, effectiveDueDate == nil,
               let rep = effectiveRecurring?.trimmingCharacters(in: .whitespaces), !rep.isEmpty {
                throw ProjectStoreError("A repeating task needs a due date. Pick another day, or stop the repeat first.")
            }
            if dueDateUpdate.present, effectiveDueDate != row.dueDate {
                sets.append("due_date = ?"); values.append(SQLValue(effectiveDueDate))
                if effectiveDueDate == nil && !dueTimeUpdate.present && row.dueTime != nil {
                    sets.append("due_time = NULL")
                }
            }
            if dueTimeUpdate.present {
                let nextTime = effectiveDueDate == nil ? nil : dueTimeUpdate.value
                if nextTime != row.dueTime {
                    sets.append("due_time = ?"); values.append(SQLValue(nextTime))
                }
            }
            var targetSection = sectionUpdate.present ? sectionUpdate.value : row.section
            let targetProjectID = projectIDUpdate.present ? projectIDUpdate.value : row.projectID
            if projectIDUpdate.present, targetProjectID == nil, targetSection == "someday" {
                targetSection = "this_week"
            }
            if let isIdea {
                targetSection = isIdea ? "someday" : (targetSection == "someday" ? "this_week" : targetSection)
            }
            if targetSection != row.section {
                sets.append("section = ?"); values.append(SQLValue(targetSection))
            }
            if projectIDUpdate.present, targetProjectID != row.projectID {
                sets.append("project_id = ?"); values.append(targetProjectID.map { .int($0) } ?? .null)
            }
            if descriptionUpdate.present, descriptionUpdate.value != row.description {
                sets.append("description = ?"); values.append(SQLValue(descriptionUpdate.value))
            }
            if recurringUpdate.present, recurringUpdate.value != row.recurring {
                sets.append("recurring = ?"); values.append(SQLValue(recurringUpdate.value))
            }
            if estimatedMinutesUpdate.present, estimatedMinutesUpdate.value != row.estimatedMinutes {
                sets.append("estimated_minutes = ?")
                values.append(estimatedMinutesUpdate.value.map { .int(Int64($0)) } ?? .null)
            }

            let statusChanges = status != nil && status != row.status
            guard !sets.isEmpty || statusChanges else { return }

            try change.task(id)
            if !sets.isEmpty {
                try connection.run("UPDATE tasks SET \(sets.joined(separator: ", ")), updated_at = datetime('now') WHERE id = ?", values + [.int(id)])
            }
            if let status, status != row.status {
                if status == "done" {
                    if Self.openStatuses.contains(row.status) {
                        let children = try database.openSubtasks(connection, of: id)
                        for child in children { try change.task(child.id) }
                        let highest = try Self.highestTaskID(connection)
                        try database.markDone(connection, taskID: id, from: row.status, note: "Completed from Woozy Mail by explicit user action.")
                        for child in children {
                            try database.markDone(connection, taskID: child.id, from: child.previousStatus,
                                                  note: "Completed with its parent #\(id) from Woozy Mail by explicit user action.")
                        }
                        try database.rollOver(connection, taskID: id, now: now)
                        for child in children { try database.rollOver(connection, taskID: child.id, now: now) }
                        for made in try connection.rows("SELECT id FROM tasks WHERE id > ?", [.int(highest)], { $0.int(0) }) { change.newTask(made, repeat: true) }
                    } else {
                        try database.markDone(connection, taskID: id, from: row.status, note: "Marked done from Woozy Mail by explicit user action.")
                    }
                } else {
                    let reopened = row.status == "done" || row.status == "skipped"
                    try connection.run(
                        reopened ? "UPDATE tasks SET status = ?, completed_at = NULL, completed_by = NULL, updated_at = datetime('now') WHERE id = ?"
                            : "UPDATE tasks SET status = ?, updated_at = datetime('now') WHERE id = ?",
                        [.text(status), .int(id)]
                    )
                    try database.writeLog(connection, taskID: id, action: reopened ? "uncompleted" : "status_changed", from: row.status, to: status,
                                          note: "Set to \(status == "in_progress" ? "doing now" : "to do") from Woozy Mail by explicit user action.")
                }
            } else {
                try database.writeLog(connection, taskID: id, action: "metadata_updated", from: row.status, to: row.status,
                                      note: "Updated task fields from Woozy Mail by explicit user action.")
            }
        }.changeID
    }

    /// The sections a write may put a task in: the engine's own list.
    static let writableSections: Set<String> = ["today", "this_week", "next_week", "upcoming", "later", "someday"]

    /// Whether `day` is a real `yyyy-MM-dd` day.
    static func isDay(_ day: String) -> Bool {
        guard day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return false }
        let calendar = sydneyCalendar()
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return false }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == parts[0] && back.month == parts[1] && back.day == parts[2]
    }

    /// sort_order 0..n for these ids in this order. Unknown ids are passed over.
    public func reorder(ids: [Int64]) throws -> String? {
        try write { connection, change in try reorder(connection, change: change, ids: ids) }.changeID
    }

    /// Link removals, link additions and one reorder as one transaction and one change. The loop check runs on the result.
    public func applyPlan(add: [(task: Int64, after: Int64)], remove: [(task: Int64, after: Int64)], order: [Int64]) throws -> String? {
        try write { connection, change in
            var graph = try Self.graph(connection)
            for link in remove {
                guard graph[link.task]?.contains(link.after) == true else { continue }
                try change.links(of: link.task)
                try connection.run("DELETE FROM task_dependencies WHERE task_id = ? AND dependency_task_id = ?", [.int(link.task), .int(link.after)])
                graph[link.task]?.remove(link.after)
                let status = try database.taskStatus(connection, taskID: link.task) ?? "todo"
                try database.writeLog(connection, taskID: link.task, action: "dependency_removed", from: status, to: status,
                                      note: "No longer waits on #\(link.after), from an accepted plan in Woozy Mail.")
            }
            for link in add {
                guard link.task != link.after, try Self.title(connection, link.task) != nil, try Self.title(connection, link.after) != nil else {
                    throw ProjectStoreError("The plan names a step that isn't there.")
                }
                guard graph[link.task]?.contains(link.after) != true else { continue }
                try change.links(of: link.task)
                try connection.run("INSERT INTO task_dependencies (task_id, dependency_task_id) VALUES (?, ?)", [.int(link.task), .int(link.after)])
                graph[link.task, default: []].insert(link.after)
                let status = try database.taskStatus(connection, taskID: link.task) ?? "todo"
                try database.writeLog(connection, taskID: link.task, action: "dependency_added", from: status, to: status,
                                      note: "Now waits on #\(link.after), from an accepted plan in Woozy Mail.")
            }
            // Checked once the whole plan is in: no step may end up waiting on itself.
            for link in add where Self.reaches(link.after, link.task, in: graph) {
                throw Self.loop(try Self.title(connection, link.after) ?? "", try Self.title(connection, link.task) ?? "")
            }
            try reorder(connection, change: change, ids: order)
        }.changeID
    }

    // MARK: The Today list and Make task

    /// Typed into Woozy Mail's Today list: it goes in Today, as the bar's own add does. A near-duplicate of an open task is refused,
    /// as the bar refuses it.
    public func addToToday(title rawTitle: String) throws -> StoreWrite<Int64> {
        let made = try write { connection, change -> Int64 in
            let title = TodoDatabase.cleanTitle(rawTitle)
            guard !title.isEmpty else { throw ProjectStoreError("A task needs a title.") }
            if try database.duplicateOpenTask(connection, title: title) != nil { throw ProjectStoreError("That task is already open.") }
            return try insertTask(connection, change: change, title: title, projectID: nil, section: "today",
                                  note: "Typed in Woozy Mail's task list by explicit user action.")
        }
        return StoreWrite(value: made.value, changeID: made.changeID)
    }

    /// An email's Make task or bridge `tasks.add`. The project is found by id or name (ignoring case); with no such project the task is in none.
    public func addTask(title rawTitle: String, projectID explicitProjectID: Int64? = nil, projectName: String?, priority: String,
                        dueDate: String?, dueTime: String?, description: String?, section: String,
                        estimatedMinutes: Int? = nil, recurring: String? = nil) throws -> StoreWrite<Int64> {
        let made = try write { connection, change -> Int64 in
            let title = TodoDatabase.cleanTitle(rawTitle)
            guard !title.isEmpty else { throw ProjectStoreError("A task needs a title.") }
            var projectID: Int64? = explicitProjectID
            if let pid = projectID {
                try Self.requireProject(connection, pid)
            } else if let name = projectName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
                projectID = try connection.rows("SELECT id FROM projects WHERE lower(name) = lower(?) ORDER BY id LIMIT 1", [.text(name)]) { $0.int(0) }.first
            }
            let id = try insertTask(connection, change: change, title: title, projectID: projectID, section: section,
                                    note: "Made from Woozy Mail by explicit user action.")
            try connection.run(
                "UPDATE tasks SET priority = ?, due_date = ?, due_time = ?, description = ?, estimated_minutes = ?, recurring = ? WHERE id = ?",
                [
                    .text(priority),
                    SQLValue(dueDate),
                    SQLValue(dueDate == nil ? nil : dueTime),
                    SQLValue(description),
                    estimatedMinutes.map { .int(Int64($0)) } ?? .null,
                    SQLValue(recurring),
                    .int(id),
                ]
            )
            return id
        }
        return StoreWrite(value: made.value, changeID: made.changeID)
    }

    // MARK: Undo

    /// Puts back exactly what that change touched, in one transaction, with a task_logs row for each task put back. Refuses when
    /// any of it has changed since, here, in the bar or anywhere else. A task the change made is taken out again (its own log rows
    /// with it); a repeat a completion put in place is marked skipped instead, as the bar's own undo does.
    public func undo(changeID: String) throws {
        let change: RecordedChange? = lock.withLock { changes[changeID] }
        guard let change else { throw ProjectStoreError("That change can't be undone any more.") }
        let connection = try database.connect(readOnly: false)
        try connection.transaction {
            let moved = ProjectStoreError("That has changed since, so it can't be undone.")
            let graph = try Self.graph(connection)
            for (id, pair) in change.tasks { if try Self.image(connection, "tasks", id) != pair.after { throw moved } }
            for (id, pair) in change.projects { if try Self.image(connection, "projects", id) != pair.after { throw moved } }
            for (id, pair) in change.links { if (graph[id] ?? []) != pair.after { throw moved } }
            for (id, pair) in change.tasks where pair.before == nil && !change.repeats.contains(id) {
                // Anything else done to a task this change made (a log row, a link to it, a subtask) means it has been used since.
                let otherLogs = try connection.rows("SELECT COUNT(*) FROM task_logs WHERE task_id = ? AND (id <= ? OR id > ?) AND action != ?",
                                                    [.int(id), .int(change.logFloor), .int(change.logCeiling), .text(Self.undoneAction)]) { $0.int(0) }.first ?? 0
                let linked = try connection.rows("SELECT task_id FROM task_dependencies WHERE dependency_task_id = ?", [.int(id)]) { $0.int(0) }
                    .contains { change.links[$0] == nil }
                let children = try connection.rows("SELECT COUNT(*) FROM tasks WHERE parent_id = ? AND id != ?", [.int(id), .int(id)]) { $0.int(0) }.first ?? 0
                if otherLogs > 0 || linked || children > 0 { throw moved }
            }
            for (id, pair) in change.projects where pair.before == nil {
                let others = try connection.rows("SELECT id FROM tasks WHERE project_id = ?", [.int(id)]) { $0.int(0) }.contains { change.tasks[$0] == nil }
                if others { throw moved }
            }

            for (id, pair) in change.links {
                try connection.run("DELETE FROM task_dependencies WHERE task_id = ?", [.int(id)])
                for other in pair.before.sorted() {
                    try connection.run("INSERT INTO task_dependencies (task_id, dependency_task_id) VALUES (?, ?)", [.int(id), .int(other)])
                }
            }
            for (id, pair) in change.projects { if let before = pair.before { try Self.restore(connection, "projects", id, before) } }
            for (id, pair) in change.tasks.sorted(by: { $0.key < $1.key }) {
                if let before = pair.before {
                    try Self.restore(connection, "tasks", id, before)
                    let from = pair.after?["status"]?.text
                    try database.writeLog(connection, taskID: id, action: Self.undoneAction, from: from, to: before["status"]?.text,
                                          note: "Change \(changeID) undone from Woozy Mail by explicit user action.")
                } else if change.repeats.contains(id) {
                    try connection.run("UPDATE tasks SET status = 'skipped', updated_at = datetime('now') WHERE id = ?", [.int(id)])
                    try database.writeLog(connection, taskID: id, action: TodoDatabase.recurrenceUndoneAction, from: "todo", to: "skipped",
                                          note: "Its completion was undone from Woozy Mail, so this repeat isn't needed.")
                } else {
                    try connection.run("DELETE FROM task_dependencies WHERE task_id = ? OR dependency_task_id = ?", [.int(id), .int(id)])
                    try connection.run("DELETE FROM task_logs WHERE task_id = ?", [.int(id)])
                    try connection.run("DELETE FROM tasks WHERE id = ?", [.int(id)])
                }
            }
            for (id, pair) in change.projects where pair.before == nil {
                try connection.run("DELETE FROM projects WHERE id = ?", [.int(id)])
            }
        }
        // Undoing is not itself undoable, and the same change can't be undone twice.
        lock.withLock {
            changes[changeID] = nil
            changeOrder.removeAll { $0 == changeID }
        }
    }

    // MARK: Writes, recorded

    /// Runs one write in one BEGIN IMMEDIATE transaction, recording before and after images of what it touched. A write that changed
    /// nothing gets no change id.
    func write<T>(_ body: (SQLiteConnection, ChangeRecorder) throws -> T) throws -> (value: T, changeID: String?) {
        let connection = try database.connect(readOnly: false)
        let (value, recorded): (T, RecordedChange?) = try connection.transaction {
            let floor = try connection.rows("SELECT COALESCE(MAX(id), 0) FROM task_logs") { $0.int(0) }.first ?? 0
            let recorder = ChangeRecorder(connection: connection)
            let value = try body(connection, recorder)
            let ceiling = try connection.rows("SELECT COALESCE(MAX(id), 0) FROM task_logs") { $0.int(0) }.first ?? 0
            return (value, try recorder.finish(logFloor: floor, logCeiling: ceiling))
        }
        guard let recorded else { return (value, nil) }
        let id: String = lock.withLock {
            counter += 1
            let id = "mail-\(session)-\(counter)"
            changes[id] = recorded
            changeOrder.append(id)
            while changeOrder.count > Self.undoLimit { changes[changeOrder.removeFirst()] = nil }
            return id
        }
        return (value, id)
    }

    private func insertTask(_ connection: SQLiteConnection, change: ChangeRecorder, title: String, projectID: Int64?, section: String,
                            note: String) throws -> Int64 {
        let order = try connection.rows("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM tasks WHERE project_id IS ?",
                                        [projectID.map { .int($0) } ?? .null]) { $0.int(0) }.first ?? 0
        try connection.run(
            """
            INSERT INTO tasks (title, status, priority, section, sort_order, project_id, context, is_focus)
            VALUES (?, 'todo', 'medium', ?, ?, ?, ?, 0)
            """,
            [.text(title), .text(section), .int(order), projectID.map { .int($0) } ?? .null, .text(Self.writerName)])
        let id = connection.lastInsertRowID
        change.newTask(id)
        try database.writeLog(connection, taskID: id, action: "created", from: nil, to: "todo", note: note)
        return id
    }

    private func reorder(_ connection: SQLiteConnection, change: ChangeRecorder, ids: [Int64]) throws {
        for (index, id) in ids.enumerated() {
            guard let row = try connection.rows("SELECT COALESCE(sort_order, 0), status FROM tasks WHERE id = ?", [.int(id)], {
                (order: $0.int(0), status: $0.text(1) ?? "todo")
            }).first, row.order != Int64(index) else { continue }
            try change.task(id)
            try connection.run("UPDATE tasks SET sort_order = ?, updated_at = datetime('now') WHERE id = ?", [.int(Int64(index)), .int(id)])
            try database.writeLog(connection, taskID: id, action: "reordered", from: row.status, to: row.status,
                                  note: "Moved to place \(index + 1) from Woozy Mail by explicit user action.")
        }
    }

    // MARK: Reads, shared

    /// One read transaction, so a write from the bar can't land half-way through a multi-query read. Run again whole when the
    /// database is busy, within the busy-timeout budget.
    func reading<T>(_ body: (SQLiteConnection) throws -> T) throws -> T {
        try SQLiteConnection.retryingBusy(budgetMilliseconds: database.busyTimeoutMilliseconds) {
            let connection = try database.connect(readOnly: true)
            try connection.execute("BEGIN")
            defer { try? connection.execute("COMMIT") }
            return try body(connection)
        }
    }

    static func summaries(_ connection: SQLiteConnection, only id: Int64? = nil,
                          graph preloadedGraph: [Int64: Set<Int64>]? = nil,
                          statusByID preloadedStatusByID: [Int64: String]? = nil) throws -> [StoreProject] {
        var projects = try connection.rows("SELECT id, name, icon, color, status FROM projects" + (id == nil ? "" : " WHERE id = ?"),
                                           id.map { [.int($0)] } ?? []) {
            StoreProject(id: $0.int(0), name: $0.text(1) ?? "", icon: $0.text(2), color: $0.text(3), status: $0.text(4) ?? "active")
        }
        guard !projects.isEmpty else { return [] }
        let stepsSQL = id == nil
            ? """
              SELECT id, project_id, status, section, COALESCE(sort_order, 0), title FROM tasks
              WHERE project_id IS NOT NULL AND NOT (COALESCE(section, '') = 'someday' AND status IN ('todo', 'in_progress'))
              """
            : """
              SELECT id, project_id, status, section, COALESCE(sort_order, 0), title FROM tasks
              WHERE project_id = ? AND NOT (COALESCE(section, '') = 'someday' AND status IN ('todo', 'in_progress'))
              """
        let steps = try connection.rows(stepsSQL, id.map { [.int($0)] } ?? []) {
            (id: $0.int(0), project: $0.int(1), status: $0.text(2) ?? "todo", order: $0.int(4), title: $0.text(5) ?? "")
        }
        guard !steps.isEmpty else { return projects }

        let graph: [Int64: Set<Int64>]
        let statusByID: [Int64: String]
        if let preloadedGraph, let preloadedStatusByID {
            graph = preloadedGraph
            statusByID = preloadedStatusByID
        } else if let id {
            let scoped = try Self.projectDependencies(connection, projectID: id)
            graph = scoped.graph
            statusByID = scoped.statusByID
        } else {
            statusByID = try Self.dependencyStatuses(connection)
            graph = try Self.graph(connection)
        }

        let byProject = Dictionary(grouping: steps, by: \.project)
        for index in projects.indices {
            let mine = byProject[projects[index].id] ?? []
            projects[index].openCount = mine.filter { openStatuses.contains($0.status) }.count
            projects[index].doneCount = mine.filter { $0.status == "done" }.count
            projects[index].nowTitle = mine.filter { $0.status == "in_progress" }.min { ($0.order, $0.id) < ($1.order, $1.id) }?.title
            projects[index].canStartCount = mine.filter { step in
                step.status == "todo" && (graph[step.id] ?? []).allSatisfy { other in
                    other == step.id || ["done", "skipped", nil].contains(statusByID[other])
                }
            }.count
        }
        return projects
    }

    static func steps(_ connection: SQLiteConnection, where filter: String, _ values: [SQLValue] = [],
                      graph preloadedGraph: [Int64: Set<Int64>]? = nil,
                      existingDeps preloadedExisting: Set<Int64>? = nil) throws -> [StoreStep] {
        let graph = try preloadedGraph ?? Self.graph(connection)
        let existing: Set<Int64>
        if let preloadedExisting {
            existing = preloadedExisting
        } else {
            existing = Set(try connection.rows("SELECT id FROM tasks WHERE id IN (SELECT dependency_task_id FROM task_dependencies)") { $0.int(0) })
        }
        return try connection.rows(
            """
            SELECT t.id, t.title, t.status, t.priority, t.due_date, t.due_time, COALESCE(t.sort_order, 0), t.section, t.project_id, t.description
            FROM tasks t WHERE \(filter) ORDER BY COALESCE(t.sort_order, 0), t.id
            """, values) { row in
            let id = row.int(0)
            let status = row.text(2) ?? "todo"
            let projectID: Int64? = row.isNull(8) ? nil : row.int(8)
            return StoreStep(id: id, title: row.text(1) ?? "", status: status, priority: row.text(3) ?? "medium", dueDate: row.text(4),
                             dueTime: row.text(5), sortOrder: Int(row.int(6)), after: (graph[id] ?? []).filter { $0 != id && existing.contains($0) }.sorted(),
                             isIdea: projectID != nil && row.text(7) == "someday" && openStatuses.contains(status), projectID: projectID,
                             description: row.text(9))
        }
    }

    static func externalSteps(_ connection: SQLiteConnection, ids: [Int64]) throws -> [StoreExternalStep] {
        guard !ids.isEmpty else { return [] }
        var found: [Int64: StoreExternalStep] = [:]
        found.reserveCapacity(ids.count)
        let chunkSize = 500
        var start = 0
        while start < ids.count {
            let end = min(start + chunkSize, ids.count)
            let chunk = Array(ids[start..<end])
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
            let rows = try connection.rows(
                "SELECT t.id, t.title, t.status, p.name FROM tasks t LEFT JOIN projects p ON p.id = t.project_id WHERE t.id IN (\(placeholders))",
                chunk.map { .int($0) }
            ) {
                StoreExternalStep(id: $0.int(0), title: $0.text(1) ?? "", status: $0.text(2) ?? "todo", projectName: $0.text(3))
            }
            for row in rows { found[row.id] = row }
            start = end
        }
        return ids.compactMap { found[$0] }
    }

    static func dependencyStatuses(_ connection: SQLiteConnection) throws -> [Int64: String] {
        Dictionary(
            try connection.rows("SELECT id, status FROM tasks WHERE id IN (SELECT dependency_task_id FROM task_dependencies)") {
                ($0.int(0), $0.text(1) ?? "todo")
            },
            uniquingKeysWith: { a, _ in a }
        )
    }

    /// Dependency graph, existing dependency IDs, and their statuses scoped to tasks belonging to a single project.
    static func projectDependencies(_ connection: SQLiteConnection, projectID: Int64) throws -> (graph: [Int64: Set<Int64>], statusByID: [Int64: String], existing: Set<Int64>) {
        var graph: [Int64: Set<Int64>] = [:]
        var statusByID: [Int64: String] = [:]
        var existing: Set<Int64> = []
        let rows = try connection.rows(
            """
            SELECT d.task_id, d.dependency_task_id, dep.id, dep.status
            FROM task_dependencies d
            JOIN tasks t ON t.id = d.task_id
            LEFT JOIN tasks dep ON dep.id = d.dependency_task_id
            WHERE t.project_id = ?
            """,
            [.int(projectID)]
        ) { (taskID: $0.int(0), depID: $0.int(1), depExists: !$0.isNull(2), depStatus: $0.text(3)) }
        for row in rows {
            graph[row.taskID, default: []].insert(row.depID)
            if row.depExists {
                existing.insert(row.depID)
                statusByID[row.depID] = row.depStatus ?? "todo"
            }
        }
        return (graph, statusByID, existing)
    }

    /// Every task's dependency set: task id to the ids it waits on.
    static func graph(_ connection: SQLiteConnection) throws -> [Int64: Set<Int64>] {
        var graph: [Int64: Set<Int64>] = [:]
        for link in try connection.rows("SELECT task_id, dependency_task_id FROM task_dependencies", [], { ($0.int(0), $0.int(1)) }) {
            graph[link.0, default: []].insert(link.1)
        }
        return graph
    }

    /// True when `start` waits, directly or further back, on `target`.
    static func reaches(_ start: Int64, _ target: Int64, in graph: [Int64: Set<Int64>]) -> Bool {
        var seen: Set<Int64> = []
        var stack = [start]
        while let next = stack.popLast() {
            if next == target { return true }
            guard seen.insert(next).inserted else { continue }
            stack += graph[next] ?? []
        }
        return false
    }

    static func loop(_ other: String, _ waiting: String) -> ProjectStoreError {
        ProjectStoreError("That would make a loop: \(other) already waits on \(waiting).")
    }

    static func title(_ connection: SQLiteConnection, _ id: Int64) throws -> String? {
        try connection.rows("SELECT title FROM tasks WHERE id = ?", [.int(id)]) { $0.text(0) ?? "" }.first
    }

    static func requireTask(_ connection: SQLiteConnection, _ id: Int64) throws {
        guard try title(connection, id) != nil else { throw noTask }
    }

    static func requireProject(_ connection: SQLiteConnection, _ id: Int64) throws {
        guard try connection.rows("SELECT 1 FROM projects WHERE id = ?", [.int(id)], { $0.int(0) }).first != nil else { throw noProject }
    }

    /// Project names are unique ignoring case, as the engine has them.
    static func checkName(_ connection: SQLiteConnection, _ name: String, except id: Int64?) throws {
        let clash = try connection.rows("SELECT id FROM projects WHERE lower(name) = lower(?)", [.text(name)]) { $0.int(0) }.contains { $0 != id }
        if clash { throw ProjectStoreError("There is already a project called \(name).") }
    }

    static func highestTaskID(_ connection: SQLiteConnection) throws -> Int64 {
        try connection.rows("SELECT COALESCE(MAX(id), 0) FROM tasks") { $0.int(0) }.first ?? 0
    }

    // MARK: Row images

    /// The whole row, every column by name, or nil when there is none.
    static func image(_ connection: SQLiteConnection, _ table: String, _ id: Int64) throws -> RowImage? {
        try connection.rows("SELECT * FROM \(table) WHERE id = ?", [.int(id)]) { row -> RowImage in
            var image: RowImage = [:]
            for column in 0..<sqlite3_column_count(row.statement) {
                guard let rawName = sqlite3_column_name(row.statement, column) else { continue }
                let name = String(cString: rawName)
                switch sqlite3_column_type(row.statement, column) {
                case SQLITE_NULL: image[name] = .null
                case SQLITE_INTEGER: image[name] = .int(row.int(column))
                case SQLITE_FLOAT: image[name] = .real(sqlite3_column_double(row.statement, column))
                default: image[name] = .text(row.text(column) ?? "")
                }
            }
            return image
        }.first
    }

    /// Writes every column of the image back onto the row.
    static func restore(_ connection: SQLiteConnection, _ table: String, _ id: Int64, _ image: RowImage) throws {
        let columns = image.keys.filter { $0 != "id" }.sorted()
        guard !columns.isEmpty else { return }
        let sets = columns.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\" = ?" }.joined(separator: ", ")
        try connection.run("UPDATE \(table) SET \(sets) WHERE id = ?", columns.map { image[$0]!.sqlValue } + [.int(id)])
    }
}

/// One stored value, as SQLite gave it back.
enum StoredValue: Equatable, Sendable {
    case null
    case int(Int64)
    case real(Double)
    case text(String)

    var sqlValue: SQLValue {
        switch self {
        case .null: .null
        case .int(let value): .int(value)
        case .real(let value): .real(value)
        case .text(let value): .text(value)
        }
    }

    var text: String? { if case .text(let value) = self { value } else { nil } }
}

typealias RowImage = [String: StoredValue]

/// What one write changed, by row: as it was before (nil: the write made it) and after.
struct RecordedChange: Sendable {
    struct Pair<T: Sendable & Equatable>: Sendable {
        var before: T?
        var after: T?
    }
    struct LinkPair: Sendable {
        var before: Set<Int64>
        var after: Set<Int64>
    }
    var tasks: [Int64: Pair<RowImage>]
    var projects: [Int64: Pair<RowImage>]
    var links: [Int64: LinkPair]
    /// Repeats the change's completion put in place.
    var repeats: Set<Int64>
    /// The task_logs ids the change wrote are in (logFloor, logCeiling].
    var logFloor: Int64
    var logCeiling: Int64
}

/// Collects the before images as a write touches rows, then the after images once it is done, inside the same transaction.
final class ChangeRecorder {
    private let connection: SQLiteConnection
    private var taskBefore: [Int64: RowImage?] = [:]
    private var projectBefore: [Int64: RowImage?] = [:]
    private var linkBefore: [Int64: Set<Int64>] = [:]
    private var repeats: Set<Int64> = []

    init(connection: SQLiteConnection) { self.connection = connection }

    /// Call before changing an existing task.
    func task(_ id: Int64) throws {
        guard taskBefore.index(forKey: id) == nil else { return }
        taskBefore.updateValue(try ProjectStore.image(connection, "tasks", id), forKey: id)
    }

    func newTask(_ id: Int64, repeat isRepeat: Bool = false) {
        taskBefore.updateValue(nil, forKey: id)
        if isRepeat { repeats.insert(id) }
    }

    func project(_ id: Int64) throws {
        guard projectBefore.index(forKey: id) == nil else { return }
        projectBefore.updateValue(try ProjectStore.image(connection, "projects", id), forKey: id)
    }

    func newProject(_ id: Int64) { projectBefore.updateValue(nil, forKey: id) }

    /// Call before changing what a task waits on.
    func links(of id: Int64) throws {
        guard linkBefore[id] == nil else { return }
        linkBefore[id] = Set(try connection.rows("SELECT dependency_task_id FROM task_dependencies WHERE task_id = ?", [.int(id)]) { $0.int(0) })
    }

    /// Nil when nothing actually changed.
    func finish(logFloor: Int64, logCeiling: Int64) throws -> RecordedChange? {
        var tasks: [Int64: RecordedChange.Pair<RowImage>] = [:]
        for (id, before) in taskBefore {
            let after = try ProjectStore.image(connection, "tasks", id)
            if before != after { tasks[id] = .init(before: before, after: after) }
        }
        var projects: [Int64: RecordedChange.Pair<RowImage>] = [:]
        for (id, before) in projectBefore {
            let after = try ProjectStore.image(connection, "projects", id)
            if before != after { projects[id] = .init(before: before, after: after) }
        }
        var links: [Int64: RecordedChange.LinkPair] = [:]
        if !linkBefore.isEmpty {
            let graph = try ProjectStore.graph(connection)
            for (id, before) in linkBefore {
                let after = graph[id] ?? []
                // A task the change made and then left with no links still counts: its images say it was made.
                if before != after || tasks[id]?.before == nil && tasks[id] != nil { links[id] = .init(before: before, after: after) }
            }
        }
        guard !tasks.isEmpty || !projects.isEmpty || !links.isEmpty else { return nil }
        return RecordedChange(tasks: tasks, projects: projects, links: links, repeats: repeats.intersection(tasks.keys),
                              logFloor: logFloor, logCeiling: logCeiling)
    }
}
