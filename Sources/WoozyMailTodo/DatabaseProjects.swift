// Woozy Mail's Tasks screen, Today list and Make task on the same SQLite task database the to-do bar uses, for a Mac without Woozy Todo's Python engine: maps the screens' protocols onto WoozyTodoCore's ProjectStore, moves an old tasks.json in once, and writes a read-only tasks-export.json after each change.
import Foundation
import WoozyMailCore
import WoozyTodoCore

/// One shared list with the to-do bar: both read and write the database at `TodoDatabase.defaultURL`. Every write is one transaction
/// with task_logs rows and a change id; Undo keeps the last 50 changes in memory (see `ProjectStore`). On first use it makes the
/// database when the bar hasn't (by the bar's own rule), moves an old `tasks.json` in once, and writes the export.
public actor DatabaseProjects: ProjectSource, TaskListSource, TodoBridge {
    public static let exportFileName = "tasks-export.json"
    public static let exportNote = "Read only. Woozy Mail writes this copy of your task list on launch and after each change made in it. "
        + "Edits here are not read back: change tasks in Woozy Mail or the to-do bar."

    public nonisolated let databaseURL: URL
    /// Woozy Mail's own folder: where an old tasks.json is looked for and the export is written.
    public nonisolated let home: URL
    public nonisolated let store: ProjectStore
    private let mayCreate: Bool
    private let now: @Sendable () -> Date
    private var ready = false
    private var importTried = false
    private var pendingNotice: String?

    /// Nothing is read or written until the first call.
    public init(database: URL, home: URL, mayCreate: Bool, busyTimeoutMilliseconds: Int32 = 3000, now: @escaping @Sendable () -> Date = { Date() }) {
        databaseURL = database
        self.home = home
        self.mayCreate = mayCreate
        self.now = now
        store = ProjectStore(database: TodoDatabase(url: database, busyTimeoutMilliseconds: busyTimeoutMilliseconds))
    }

    public nonisolated var exportFile: URL { home.appendingPathComponent(Self.exportFileName) }
    public nonisolated var oldFile: URL { home.appendingPathComponent(TasksFile.fileName) }

    // MARK: First use

    /// Makes the database if it may, moves tasks.json in once, and writes the export. Safe to call again; the app calls it on launch.
    public func start() throws {
        if !ready {
            if mayCreate {
                do { try TodoDatabase(url: databaseURL).createIfMissing() } catch { throw Self.mail(error, path: databaseURL) }
            } else if !FileManager.default.fileExists(atPath: databaseURL.path) {
                throw MailError("Your task list isn't there yet, so nothing can be shown or saved. Open the to-do bar once to make it: \(Self.shortPath(databaseURL))")
            }
            ready = true
        }
        if !importTried {
            importTried = true
            importOldFile()
        }
        writeExport()
    }

    /// What the move from tasks.json had to say, once: that it happened, or why the old file was left alone. Nil when there was nothing.
    public func takeNotice() -> String? {
        defer { pendingNotice = nil }
        return pendingNotice
    }

    private func prepare() throws {
        if !ready || !importTried { try start() }
    }

    // MARK: ProjectSource

    public func projects(includeArchived: Bool) async throws -> [ProjectSummary] {
        try reading { try $0.projects(includeArchived: includeArchived).map(Self.summary) }
    }

    public func project(id: Int) async throws -> ProjectDetail {
        try reading { store in
            let detail = try store.project(id: Int64(id))
            return ProjectDetail(project: Self.summary(detail.project), steps: detail.steps.map(Self.step),
                                 external: detail.external.map { ExternalStep(id: Int($0.id), title: $0.title, status: Self.status($0.status), projectName: $0.projectName) })
        }
    }

    public func looseTasks() async throws -> [ProjectStep] {
        try reading { try $0.looseTasks().map(Self.step) }
    }

    public func createProject(name: String, icon: String?, color: String?, fromTask: Int?) async throws -> ProjectSummary {
        let made = try writing { try $0.createProject(name: name, icon: icon, color: color, fromTask: fromTask.map(Int64.init)) }
        return Self.summary(made.value)
    }

    public func updateProject(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) async throws -> String? {
        try writing { try $0.updateProject(id: Int64(id), name: name, icon: icon, color: color, status: status?.rawValue) }
    }

    public func dissolveProject(id: Int) async throws -> String? {
        try writing { try $0.dissolveProject(id: Int64(id)) }
    }

    public func addStep(projectID: Int?, title: String, after: [Int], idea: Bool) async throws -> CreatedTask {
        let made = try writing { try $0.addStep(projectID: projectID.map(Int64.init), title: title, after: after.map(Int64.init), idea: idea) }
        return CreatedTask(id: Int(made.value), title: TodoDatabase.cleanTitle(title), changeID: made.changeID)
    }

    public func moveTask(id: Int, toProject projectID: Int?) async throws -> String? {
        try writing { try $0.moveTask(id: Int64(id), toProject: projectID.map(Int64.init)) }
    }

    public func addDependency(task: Int, after: Int) async throws -> String? {
        try writing { try $0.addDependency(task: Int64(task), after: Int64(after)) }
    }

    public func removeDependency(task: Int, after: Int) async throws -> String? {
        try writing { try $0.removeDependency(task: Int64(task), after: Int64(after)) }
    }

    public func setStatus(task: Int, status: StepStatus) async throws -> String? {
        let now = now()
        return try writing { try $0.setStatus(task: Int64(task), status: status.rawValue, now: now) }
    }

    public func setIdea(task: Int, idea: Bool) async throws -> String? {
        try writing { try $0.setIdea(task: Int64(task), idea: idea) }
    }

    public func rename(task: Int, title: String) async throws -> String? {
        try writing { try $0.rename(task: Int64(task), title: title) }
    }

    public func setDue(task: Int, day: String?) async throws -> String? {
        try writing { try $0.setDue(task: Int64(task), day: day) }
    }

    public func reorder(ids: [Int]) async throws -> String? {
        try writing { try $0.reorder(ids: ids.map(Int64.init)) }
    }

    public func applyPlan(add: [StepLink], remove: [StepLink], order: [Int]) async throws -> String? {
        try writing {
            try $0.applyPlan(add: add.map { (Int64($0.task), Int64($0.after)) }, remove: remove.map { (Int64($0.task), Int64($0.after)) },
                             order: order.map(Int64.init))
        }
    }

    public func undo(changeID: String) async throws {
        try prepare()
        do { try store.undo(changeID: changeID) } catch { throw Self.mail(error, path: databaseURL) }
        writeExport()
    }

    // MARK: TaskListSource

    /// The bar's own Today lane. The database is always current, so there is no "as of".
    public func today() async throws -> TodoDay {
        let now = now()
        return try reading { store in
            TodoDay(tasks: try store.today(now: now).map { task in
                TodoItem(id: Int(task.id), title: task.title, dueDate: task.dueDate, dueTime: task.dueTime, project: task.projectName,
                         inProgress: task.status == "in_progress", section: task.section, estimatedMinutes: task.estimatedMinutes)
            }, asOf: nil)
        }
    }

    public func complete(id: Int) async throws -> String? {
        try await setStatus(task: id, status: .done)
    }

    /// The catch-up pass's move: the day and, when it changes, the section, in one change so one Undo puts both back.
    public func reschedule(id: Int, day: String?, section: String?, clearsTime: Bool) async throws -> String? {
        try writing { try $0.setDue(task: Int64(id), day: day, section: section, clearsTime: clearsTime) }
    }

    public func add(title: String) async throws -> CreatedTask {
        let made = try writing { try $0.addToToday(title: title) }
        return CreatedTask(id: Int(made.value), title: TodoDatabase.cleanTitle(title), changeID: made.changeID)
    }

    // MARK: TodoBridge (an email's Make task)

    public func isAvailable() async -> Bool {
        (try? prepare()) != nil
    }

    /// Due today or earlier goes in Today, else This week, as with Woozy Todo. The email's sender and link go in the description.
    public func addTask(_ task: NewTask) async throws -> CreatedTask {
        var lines = [WoozyTodoBridge.description(for: task)].filter { !$0.isEmpty }
        if let deadline = task.deadline { lines.append(WoozyTodoBridge.dueSource(deadline, senderLine: task.senderLine)) }
        let section = WoozyTodoBridge.section(for: task.deadline, today: LocalTime.dayString(now()))
        let made = try writing {
            try $0.addTask(title: WoozyTodoBridge.oneLine(task.title, limit: 200), projectName: task.project, priority: task.priority.rawValue,
                           dueDate: task.deadline?.date, dueTime: task.deadline?.time, description: lines.isEmpty ? nil : lines.joined(separator: "\n"),
                           section: section)
        }
        return CreatedTask(id: Int(made.value), title: TodoDatabase.cleanTitle(WoozyTodoBridge.oneLine(task.title, limit: 200)), changeID: made.changeID)
    }

    public func completeTask(id: Int) async throws {
        _ = try await setStatus(task: id, status: .done)
    }

    public func projects() async -> [String] {
        (try? reading { try $0.activeProjectNames() }) ?? []
    }

    public func undoChange(id: String) async throws {
        try await undo(changeID: id)
    }

    // MARK: Running

    private func reading<T>(_ body: (ProjectStore) throws -> T) throws -> T {
        try prepare()
        do { return try body(store) } catch { throw Self.mail(error, path: databaseURL) }
    }

    /// A write, then the export when it changed something.
    private func writing<T>(_ body: (ProjectStore) throws -> T) throws -> T {
        let value = try reading(body)
        writeExport()
        return value
    }

    /// Every failure as one plain sentence, the same type the rest of the app shows.
    static func mail(_ error: Error, path: URL) -> MailError {
        if let mail = error as? MailError { return mail }
        if let refusal = error as? ProjectStoreError { return MailError(refusal.message) }
        switch error as? TodoError {
        case .busy?: return MailError("The task list is busy with another change. Try again in a moment.")
        case .unavailable?: return MailError("Your task list couldn't be opened: \(shortPath(path))")
        case .schemaDrift?: return MailError("Your task list is laid out in a way this version can't use, so nothing was changed.")
        case .duplicateOpenTask?: return MailError("That task is already open.")
        case .invalidTitle?: return MailError("A task needs a title.")
        case .taskNotFound?: return MailError("That task isn't there any more. Refresh and try again.")
        case .taskNotOpen?: return MailError("That task is already done.")
        default: return MailError("That change couldn't be saved, so nothing changed: \(error.localizedDescription)")
        }
    }

    static func shortPath(_ file: URL) -> String {
        let home = NSHomeDirectory()
        return file.path.hasPrefix(home + "/") ? "~" + file.path.dropFirst(home.count) : file.path
    }

    // MARK: Shapes

    static func status(_ word: String) -> StepStatus { StepStatus(rawValue: word) ?? .todo }

    static func summary(_ project: StoreProject) -> ProjectSummary {
        ProjectSummary(id: Int(project.id), name: project.name, icon: project.icon, color: project.color, status: ProjectStatus(rawValue: project.status) ?? .active,
                       openCount: project.openCount, doneCount: project.doneCount, nowTitle: project.nowTitle, canStartCount: project.canStartCount)
    }

    static func step(_ step: StoreStep) -> ProjectStep {
        ProjectStep(id: Int(step.id), title: step.title, status: status(step.status), priority: step.priority, dueDate: step.dueDate, dueTime: step.dueTime,
                    sortOrder: step.sortOrder, after: step.after.map(Int.init), isIdea: step.isIdea, projectID: step.projectID.map(Int.init))
    }

    // MARK: Moving tasks.json in

    /// Once: reads tasks.json, adds all of it in one transaction, then renames the file to tasks.imported-<date>.json. A file that
    /// can't be read is left exactly as it is, and the app goes on with the database.
    private func importOldFile() {
        let file = oldFile
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            if try store.importRecord() != nil {
                pendingNotice = "Your old tasks.json was already moved into the shared task list, so it isn't read again."
                return
            }
        } catch {
            pendingNotice = "Your old tasks.json was left as it is, because the task list couldn't be read: \(Self.mail(error, path: databaseURL).message)"
            return
        }
        let world: TasksWorld
        do {
            world = try TasksFile.decode(try Data(contentsOf: file))
        } catch {
            let why = (error as? MailError)?.message ?? error.localizedDescription
            pendingNotice = "Your old tasks.json couldn't be read, so it was left as it is and nothing was moved from it. \(why)"
            Log.note("tasks", "tasks.json left alone: it couldn't be read")
            return
        }
        let target = Self.freeName(in: home, day: LocalTime.dayString(now()))
        let projects = world.projects.values.map { project in
            ImportedProject(fileID: project.id, name: project.name, icon: project.icon, color: project.color, status: project.status.rawValue,
                            notes: Self.kept(project.extra))
        }
        let tasks = world.items.values.map { item in
            ImportedTask(fileID: item.id, projectFileID: item.projectID, title: item.title, status: item.status.rawValue, priority: item.priority,
                         dueDate: item.dueDate, dueTime: item.dueTime, sortOrder: item.sortOrder, isIdea: item.isIdea, after: item.after,
                         kept: Self.kept(item.extra))
        }
        let topLevel = world.extra.isEmpty ? nil : (try? JSONEncoder.sorted.encode(JSONValue.object(world.extra))).map { String(decoding: $0, as: UTF8.self) }
        do {
            let outcome = try store.importTasks(projects: projects, tasks: tasks, topLevel: topLevel, movedTo: target.lastPathComponent, now: now())
            guard !outcome.alreadyImported else { return }
        } catch {
            pendingNotice = "Your old tasks.json couldn't be moved into the shared task list, so it was left as it is. \(Self.mail(error, path: databaseURL).message)"
            Log.note("tasks", "tasks.json import failed and was rolled back")
            return
        }
        do {
            try FileManager.default.moveItem(at: file, to: target)
            pendingNotice = "Your tasks from tasks.json are now in the task list you share with the to-do bar."
        } catch {
            pendingNotice = "Your tasks are now in the shared task list, but tasks.json couldn't be renamed. It won't be read again."
        }
        Log.note("tasks", "tasks.json moved into the task database")
    }

    /// tasks.imported-<date>.json, or with -2, -3 ... when that is taken. Nothing is ever written over.
    static func freeName(in folder: URL, day: String) -> URL {
        var round = 1
        while true {
            let name = round == 1 ? "tasks.imported-\(day).json" : "tasks.imported-\(day)-\(round).json"
            let url = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            round += 1
        }
    }

    /// Keys the database has no column for, as "key: value" lines under a heading, so a person can still read them.
    static func kept(_ extra: [String: JSONValue]) -> String? {
        guard !extra.isEmpty else { return nil }
        let lines = extra.keys.sorted().map { key -> String in
            switch extra[key]! {
            case .string(let text): return "\(key): \(text)"
            case let value: return "\(key): " + ((try? JSONEncoder.sorted.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "")
            }
        }
        return (["Kept from tasks.json:"] + lines).joined(separator: "\n")
    }

    // MARK: The read-only export

    /// The whole list in tasks.json's shape, with "read_only": true. Written whole and swapped in, so a reader never sees half.
    private func writeExport() {
        guard ready else { return }
        do {
            let all = try store.everything()
            var world = TasksWorld()
            for project in all.projects {
                world.projects[Int(project.id)] = TasksWorld.Project(id: Int(project.id), name: project.name, icon: project.icon, color: project.color,
                                                                     status: ProjectStatus(rawValue: project.status) ?? .active)
            }
            for step in all.steps {
                var item = TasksWorld.Item(id: Int(step.id), title: step.title, status: Self.status(step.status), priority: step.priority, dueDate: step.dueDate,
                                           dueTime: step.dueTime, sortOrder: step.sortOrder, isIdea: step.isIdea, projectID: step.projectID.map(Int.init),
                                           after: step.after.map(Int.init))
                if let description = step.description, !description.isEmpty { item.extra["description"] = .string(description) }
                world.items[item.id] = item
            }
            world.extra = ["read_only": .bool(true), "note": .string(Self.exportNote)]
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try TasksFile.encode(world).write(to: exportFile, options: .atomic)
        } catch {
            Log.note("tasks", "the read-only export couldn't be written")
        }
    }
}

extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
