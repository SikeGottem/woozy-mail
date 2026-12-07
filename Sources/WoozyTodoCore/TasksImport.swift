// Moves Woozy Mail's old tasks.json into the task database once, in one transaction: projects, steps, loose tasks, statuses, links, ideas, order, due dates and priority, with new ids and a kept map, and a settings row so it never runs twice.
import Foundation

/// A project as tasks.json had it. `notes` carries keys the database has no column for.
public struct ImportedProject: Sendable {
    public var fileID: Int
    public var name: String
    public var icon: String?
    public var color: String?
    public var status: String
    public var notes: String?
    public init(fileID: Int, name: String, icon: String? = nil, color: String? = nil, status: String = "active", notes: String? = nil) {
        self.fileID = fileID; self.name = name; self.icon = icon; self.color = color; self.status = status; self.notes = notes
    }
}

/// A task as tasks.json had it, with its file ids. `kept` is text for keys the database has no column for (an email's link and
/// sender, notes), written into the task's description so nothing is dropped.
public struct ImportedTask: Sendable {
    public var fileID: Int
    public var projectFileID: Int?
    public var title: String
    public var status: String
    public var priority: String
    public var dueDate: String?
    public var dueTime: String?
    public var sortOrder: Int
    public var isIdea: Bool
    public var after: [Int]
    public var kept: String?
    public init(fileID: Int, projectFileID: Int? = nil, title: String, status: String = "todo", priority: String = "medium", dueDate: String? = nil,
                dueTime: String? = nil, sortOrder: Int = 0, isIdea: Bool = false, after: [Int] = [], kept: String? = nil) {
        self.fileID = fileID; self.projectFileID = projectFileID; self.title = title; self.status = status; self.priority = priority
        self.dueDate = dueDate; self.dueTime = dueTime; self.sortOrder = sortOrder; self.isIdea = isIdea; self.after = after; self.kept = kept
    }
}

public struct ImportOutcome: Equatable, Sendable {
    /// True when an import was already recorded, so nothing was written this time.
    public var alreadyImported: Bool
    /// File id to database id.
    public var projects: [Int: Int64]
    public var tasks: [Int: Int64]
    /// Projects whose name was taken already, so they came in under another: old name to new.
    public var renamed: [String: String]
    /// Links left out (to a task that wasn't in the file, to itself, or closing a loop). Each is written in the task's description.
    public var linksLeftOut: Int
}

extension ProjectStore {
    /// The settings row that records the import. Its value says when, where the file went, and the id map.
    public static let importMarkerKey = "woozy_mail.tasks_json_imported"

    /// The import record, or nil when nothing was ever imported.
    public func importRecord() throws -> String? {
        try reading { connection in
            try connection.rows("SELECT value FROM settings WHERE key = ?", [.text(Self.importMarkerKey)]) { $0.text(0) ?? "" }.first
        }
    }

    /// Adds everything in one transaction and records it, or writes nothing. Never overwrites: what is already in the database stays,
    /// and a project whose name is taken comes in as "<name> (from tasks.json)". Open tasks in no project go in Today, which is where
    /// Woozy Mail's Today list showed them. Done tasks keep no completion time, so they don't count as done today. Not undoable.
    public func importTasks(projects: [ImportedProject], tasks: [ImportedTask], topLevel: String?, movedTo: String, now: Date = Date()) throws -> ImportOutcome {
        let connection = try database.connect(readOnly: false)
        return try connection.transaction {
            if try connection.rows("SELECT 1 FROM settings WHERE key = ?", [.text(Self.importMarkerKey)], { $0.int(0) }).first != nil {
                return ImportOutcome(alreadyImported: true, projects: [:], tasks: [:], renamed: [:], linksLeftOut: 0)
            }
            var taken = Set(try connection.rows("SELECT lower(name) FROM projects") { $0.text(0) ?? "" })
            var projectMap: [Int: Int64] = [:]
            var renamed: [String: String] = [:]
            for project in projects.sorted(by: { $0.fileID < $1.fileID }) {
                let base = project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled project" : project.name
                var name = base
                var round = 1
                while taken.contains(name.lowercased()) {
                    name = round == 1 ? "\(base) (from tasks.json)" : "\(base) (from tasks.json \(round))"
                    round += 1
                }
                if name != base { renamed[base] = name }
                taken.insert(name.lowercased())
                let status = Self.projectStatuses.contains(project.status) ? project.status : "active"
                try connection.run("INSERT INTO projects (name, type, color, icon, status, notes) VALUES (?, 'personal', COALESCE(?, '#3b82f6'), ?, ?, ?)",
                                   [.text(name), SQLValue(project.color), SQLValue(project.icon), .text(status), SQLValue(project.notes)])
                projectMap[project.fileID] = connection.lastInsertRowID
            }

            var taskMap: [Int: Int64] = [:]
            let ordered = tasks.sorted { ($0.projectFileID ?? -1, $0.sortOrder, $0.fileID) < ($1.projectFileID ?? -1, $1.sortOrder, $1.fileID) }
            for task in ordered {
                let status = ["todo", "in_progress", "done", "skipped"].contains(task.status) ? task.status : "todo"
                let projectID = task.projectFileID.flatMap { projectMap[$0] }
                let open = Self.openStatuses.contains(status)
                let section = open && projectID == nil ? "today" : (open && task.isIdea && projectID != nil ? "someday" : "this_week")
                let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : task.title
                try connection.run(
                    """
                    INSERT INTO tasks (title, description, project_id, status, priority, due_date, due_time, section, sort_order, context, is_focus,
                                       completed_by)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)
                    """,
                    [.text(title), SQLValue(task.kept), projectID.map { .int($0) } ?? .null, .text(status), .text(task.priority), SQLValue(task.dueDate),
                     SQLValue(task.dueTime), .text(section), .int(Int64(task.sortOrder)), .text(Self.writerName),
                     SQLValue(status == "done" ? "woozy-mail-import" : nil)])
                let id = connection.lastInsertRowID
                taskMap[task.fileID] = id
                try database.writeLog(connection, taskID: id, action: "created", from: nil, to: status,
                                      note: "Moved in from Woozy Mail's tasks.json (task \(task.fileID) there).")
            }

            // Links last, once every task has its new id. One that would close a loop is left out, or both tasks would wait forever.
            var graph = try Self.graph(connection)
            var leftOut = 0
            for task in tasks.sorted(by: { $0.fileID < $1.fileID }) {
                guard let id = taskMap[task.fileID] else { continue }
                var notes: [String] = []
                for other in Set(task.after).sorted() {
                    guard other != task.fileID else { notes.append("It waited on itself in tasks.json; that link was left out."); continue }
                    guard let target = taskMap[other] else { notes.append("It waited on task \(other) in tasks.json, which wasn't in the file."); continue }
                    if Self.reaches(target, id, in: graph) {
                        notes.append("It waited on task \(other) in tasks.json too, but that made a loop, so that link was left out.")
                        continue
                    }
                    graph[id, default: []].insert(target)
                    try connection.run("INSERT OR IGNORE INTO task_dependencies (task_id, dependency_task_id) VALUES (?, ?)", [.int(id), .int(target)])
                }
                guard !notes.isEmpty else { continue }
                leftOut += notes.count
                let description = ([task.kept].compactMap { $0 } + notes).joined(separator: "\n")
                try connection.run("UPDATE tasks SET description = ? WHERE id = ?", [.text(description), .int(id)])
            }

            var record: [String: Any] = [
                "imported_at": ISO8601DateFormatter().string(from: now),
                "moved_to": movedTo,
                "projects": Dictionary(uniqueKeysWithValues: projectMap.map { (String($0.key), $0.value) }),
                "tasks": Dictionary(uniqueKeysWithValues: taskMap.map { (String($0.key), $0.value) }),
            ]
            if !renamed.isEmpty { record["renamed"] = renamed }
            if let topLevel { record["kept"] = topLevel }
            let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            try connection.run("INSERT INTO settings (key, value) VALUES (?, ?)", [.text(Self.importMarkerKey), .text(String(decoding: data, as: UTF8.self))])
            return ImportOutcome(alreadyImported: false, projects: projectMap, tasks: taskMap, renamed: renamed, linksLeftOut: leftOut)
        }
    }
}
