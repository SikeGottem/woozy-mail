// Woozy Mail's Tasks screen, Today list and Make task on the same SQLite task database the to-do bar uses, for a Mac without Woozy Todo's Python engine: maps the screens' protocols onto WoozyTodoCore's ProjectStore, moves an old tasks.json in once, and writes a read-only tasks-export.json after each change.
import Dispatch
import Foundation
import WoozyMailCore
import WoozyTodoCore

/// One consistent read of projects, project details and loose tasks from a single SQLite read transaction, paired with the database fingerprint.
public struct ProjectsSnapshot: Hashable, Sendable {
    public var projects: [ProjectSummary]
    public var details: [Int: ProjectDetail]
    public var loose: [ProjectStep]
    public var fingerprint: String

    public init(projects: [ProjectSummary], details: [Int: ProjectDetail], loose: [ProjectStep], fingerprint: String) {
        self.projects = projects
        self.details = details
        self.loose = loose
        self.fingerprint = fingerprint
    }
}

/// One shared list with the to-do bar: both read and write the database at `TodoDatabase.defaultURL`. Every write is one transaction
/// with task_logs rows and a change id; Undo keeps the last 50 changes in memory (see `ProjectStore`). On first use it makes the
/// database when the bar hasn't (by the bar's own rule), moves an old `tasks.json` in once, and writes the export.
///
/// All synchronous SQLite I/O runs on a dedicated serial `DispatchQueue` so SQLite busy retries never block Swift Concurrency threads.
public actor DatabaseProjects: ProjectSource, TaskListSource, TodoBridge {
    public static let exportFileName = "tasks-export.json"
    public static let exportNote = "Read only. Woozy Mail writes this copy of your task list on launch and after each change made in it. "
        + "Edits here are not read back: change tasks in Woozy Mail or the to-do bar."
    public static let defaultExportDebounce: Duration = .milliseconds(1500)

    struct Stats: Equatable, Sendable {
        var snapshotReads: Int = 0
        var projectFallbackReads: Int = 0
        var todayReads: Int = 0
        var exportWrites: Int = 0
    }

    public nonisolated let databaseURL: URL
    /// Woozy Mail's own folder: where an old tasks.json is looked for and the export is written.
    public nonisolated let home: URL
    public nonisolated let store: ProjectStore

    private nonisolated let queue = DispatchQueue(label: "woozy-mail.tasks-db", qos: .userInitiated)
    private nonisolated let worker: Worker
    private let exportDebounce: Duration
    private var exportTask: Task<Void, Never>?
    private var exportPending = false
    private var exportGeneration: UInt64 = 0

    /// Nothing is read or written until the first call.
    public init(database: URL, home: URL, mayCreate: Bool, busyTimeoutMilliseconds: Int32 = 3000,
                now: @escaping @Sendable () -> Date = { Date() },
                exportDebounce: Duration = DatabaseProjects.defaultExportDebounce) {
        let store = ProjectStore(database: TodoDatabase(url: database, busyTimeoutMilliseconds: busyTimeoutMilliseconds))
        self.databaseURL = database
        self.home = home
        self.store = store
        self.exportDebounce = exportDebounce
        self.worker = Worker(databaseURL: database, home: home, mayCreate: mayCreate, store: store, now: now)
    }

    deinit {
        exportTask?.cancel()
    }

    public nonisolated var exportFile: URL { home.appendingPathComponent(Self.exportFileName) }
    public nonisolated var oldFile: URL { home.appendingPathComponent(TasksFile.fileName) }

    // MARK: First use & export flushing

    /// Makes the database if it may, moves tasks.json in once, and writes the export. Safe to call again; the app calls it on launch.
    public func start() async throws {
        exportTask?.cancel()
        exportTask = nil
        exportPending = false
        exportGeneration &+= 1
        try await runOnQueue { [worker] in
            try worker.start()
        }
    }

    /// What the move from tasks.json had to say, once: that it happened, or why the old file was left alone. Nil when there was nothing.
    public func takeNotice() async -> String? {
        await runOnQueueNonThrowing { [worker] in
            worker.takeNotice()
        }
    }

    /// Flushes any pending debounced export immediately and waits until the export file write has completed.
    public func flushExport() async {
        exportTask?.cancel()
        exportTask = nil
        let shouldWrite = exportPending
        exportPending = false
        exportGeneration &+= 1
        await runOnQueueNonThrowing { [worker] in
            if shouldWrite {
                worker.writeExport()
            }
        }
    }

    /// Current read/write cache counters for tests.
    func stats() async -> Stats {
        await runOnQueueNonThrowing { [worker] in
            worker.stats
        }
    }

    // MARK: Batch snapshot

    /// Single-transaction snapshot of projects, project details and loose tasks, served from cache when the database fingerprint is unchanged.
    public func projectsSnapshot(includeArchived: Bool = false) async throws -> ProjectsSnapshot {
        try await runOnQueue { [worker] in
            try worker.projectsSnapshot(includeArchived: includeArchived)
        }
    }

    // MARK: ProjectSource

    public func projects(includeArchived: Bool) async throws -> [ProjectSummary] {
        try await runOnQueue { [worker] in
            try worker.projectsSnapshot(includeArchived: includeArchived).projects
        }
    }

    public func project(id: Int) async throws -> ProjectDetail {
        try await runOnQueue { [worker] in
            try worker.project(id: id)
        }
    }

    public func looseTasks() async throws -> [ProjectStep] {
        try await runOnQueue { [worker] in
            try worker.looseTasks()
        }
    }

    public func createProject(name: String, icon: String?, color: String?, fromTask: Int?) async throws -> ProjectSummary {
        let made = try await writing { try $0.createProject(name: name, icon: icon, color: color, fromTask: fromTask.map(Int64.init)) }
        return Self.summary(made.value)
    }

    public func updateProject(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) async throws -> String? {
        try await writing { try $0.updateProject(id: Int64(id), name: name, icon: icon, color: color, status: status?.rawValue) }
    }

    public func dissolveProject(id: Int) async throws -> String? {
        try await writing { try $0.dissolveProject(id: Int64(id)) }
    }

    public func addStep(projectID: Int?, title: String, after: [Int], idea: Bool) async throws -> CreatedTask {
        let made = try await writing { try $0.addStep(projectID: projectID.map(Int64.init), title: title, after: after.map(Int64.init), idea: idea) }
        return CreatedTask(id: Int(made.value), title: TodoDatabase.cleanTitle(title), changeID: made.changeID)
    }

    public func moveTask(id: Int, toProject projectID: Int?) async throws -> String? {
        try await writing { try $0.moveTask(id: Int64(id), toProject: projectID.map(Int64.init)) }
    }

    public func addDependency(task: Int, after: Int) async throws -> String? {
        try await writing { try $0.addDependency(task: Int64(task), after: Int64(after)) }
    }

    public func removeDependency(task: Int, after: Int) async throws -> String? {
        try await writing { try $0.removeDependency(task: Int64(task), after: Int64(after)) }
    }

    public func setStatus(task: Int, status: StepStatus) async throws -> String? {
        let now = worker.now()
        return try await writing { try $0.setStatus(task: Int64(task), status: status.rawValue, now: now) }
    }

    public func setIdea(task: Int, idea: Bool) async throws -> String? {
        try await writing { try $0.setIdea(task: Int64(task), idea: idea) }
    }

    public func rename(task: Int, title: String) async throws -> String? {
        try await writing { try $0.rename(task: Int64(task), title: title) }
    }

    public func setDue(task: Int, day: String?) async throws -> String? {
        try await writing { try $0.setDue(task: Int64(task), day: day) }
    }

    public func setDueWithTime(task: Int, day: String?, dueTimeUpdate: (present: Bool, value: String?), clearsTime: Bool) async throws -> String? {
        try await writing { try $0.setDue(task: Int64(task), day: day, dueTimeUpdate: dueTimeUpdate, clearsTime: clearsTime) }
    }

    public func setPriority(task: Int, priority: String) async throws -> String? {
        try await writing { try $0.setPriority(task: Int64(task), priority: priority) }
    }

    public func softArchiveTask(id: Int) async throws -> String? {
        try await writing { try $0.softArchiveTask(id: Int64(id)) }
    }

    public func addRichTask(
        title: String,
        projectID: Int?,
        projectName: String?,
        priority: String,
        dueDate: String?,
        dueTime: String?,
        description: String?,
        section: String,
        estimatedMinutes: Int?,
        recurring: String?
    ) async throws -> StoreWrite<Int64> {
        try await writing {
            try $0.addTask(
                title: title,
                projectID: projectID.map(Int64.init),
                projectName: projectName,
                priority: priority,
                dueDate: dueDate,
                dueTime: dueTime,
                description: description,
                section: section,
                estimatedMinutes: estimatedMinutes,
                recurring: recurring
            )
        }
    }

    public func updateTask(
        id: Int,
        title: String? = nil,
        status: StepStatus? = nil,
        priority: String? = nil,
        dueDateUpdate: (present: Bool, value: String?) = (false, nil),
        dueTimeUpdate: (present: Bool, value: String?) = (false, nil),
        sectionUpdate: (present: Bool, value: String?) = (false, nil),
        projectIDUpdate: (present: Bool, value: Int?) = (false, nil),
        isIdea: Bool? = nil,
        descriptionUpdate: (present: Bool, value: String?) = (false, nil),
        recurringUpdate: (present: Bool, value: String?) = (false, nil),
        estimatedMinutesUpdate: (present: Bool, value: Int?) = (false, nil)
    ) async throws -> String? {
        let now = worker.now()
        let pidUpdate = (present: projectIDUpdate.present, value: projectIDUpdate.value.map(Int64.init))
        return try await writing {
            try $0.updateTask(
                id: Int64(id),
                title: title,
                status: status?.rawValue,
                priority: priority,
                dueDateUpdate: dueDateUpdate,
                dueTimeUpdate: dueTimeUpdate,
                sectionUpdate: sectionUpdate,
                projectIDUpdate: pidUpdate,
                isIdea: isIdea,
                descriptionUpdate: descriptionUpdate,
                recurringUpdate: recurringUpdate,
                estimatedMinutesUpdate: estimatedMinutesUpdate,
                now: now
            )
        }
    }

    public func fullTask(id: Int) async throws -> StoreFullTask? {
        try await runOnQueue { [worker] in
            try worker.prepare()
            return try worker.store.fullTask(id: Int64(id))
        }
    }

    public func allFullTasks(includeDone: Bool, projectID: Int? = nil) async throws -> [StoreFullTask] {
        try await runOnQueue { [worker] in
            try worker.prepare()
            return try worker.store.allFullTasks(includeDone: includeDone, projectID: projectID.map(Int64.init))
        }
    }

    public func reorder(ids: [Int]) async throws -> String? {
        try await writing { try $0.reorder(ids: ids.map(Int64.init)) }
    }

    public func applyPlan(add: [StepLink], remove: [StepLink], order: [Int]) async throws -> String? {
        try await writing {
            try $0.applyPlan(add: add.map { (Int64($0.task), Int64($0.after)) }, remove: remove.map { (Int64($0.task), Int64($0.after)) },
                             order: order.map(Int64.init))
        }
    }

    public func undo(changeID: String) async throws {
        let immediateExport = exportDebounce <= .zero
        try await runOnQueue { [worker] in
            try worker.undo(changeID: changeID, writeExportImmediately: immediateExport)
        }
        if !immediateExport {
            scheduleExport()
        }
    }

    // MARK: TaskListSource

    /// The bar's own Today lane. The database is always current, so there is no "as of".
    public func today() async throws -> TodoDay {
        try await runOnQueue { [worker] in
            try worker.today()
        }
    }

    public func complete(id: Int) async throws -> String? {
        try await setStatus(task: id, status: .done)
    }

    /// The catch-up pass's move: the day and, when it changes, the section, in one change so one Undo puts both back.
    public func reschedule(id: Int, day: String?, section: String?, clearsTime: Bool) async throws -> String? {
        try await writing { try $0.setDue(task: Int64(id), day: day, section: section, clearsTime: clearsTime) }
    }

    public func moveToIdeas(id: Int) async throws -> String? { try await setIdea(task: id, idea: true) }

    /// Kept and marked skipped, never deleted, so Undo puts it straight back.
    public func drop(id: Int) async throws -> TaskDrop { .dropped(changeID: try await softArchiveTask(id: id)) }

    public func add(title: String) async throws -> CreatedTask {
        let made = try await writing { try $0.addToToday(title: title) }
        return CreatedTask(id: Int(made.value), title: TodoDatabase.cleanTitle(title), changeID: made.changeID)
    }

    // MARK: TodoBridge (an email's Make task)

    public func isAvailable() async -> Bool {
        (try? await runOnQueue { [worker] in try worker.prepare() }) != nil
    }

    /// Due today or earlier goes in Today, else This week, as with Woozy Todo. The email's sender and link go in the description.
    public func addTask(_ task: NewTask) async throws -> CreatedTask {
        var lines = [WoozyTodoBridge.description(for: task)].filter { !$0.isEmpty }
        if let deadline = task.deadline { lines.append(WoozyTodoBridge.dueSource(deadline, senderLine: task.senderLine)) }
        let section = WoozyTodoBridge.section(for: task.deadline, today: LocalTime.dayString(worker.now()))
        let cleanTitle = WoozyTodoBridge.oneLine(task.title, limit: 200)
        let description = lines.isEmpty ? nil : lines.joined(separator: "\n")
        let made = try await writing {
            try $0.addTask(title: cleanTitle, projectName: task.project, priority: task.priority.rawValue,
                           dueDate: task.deadline?.date, dueTime: task.deadline?.time, description: description,
                           section: section)
        }
        return CreatedTask(id: Int(made.value), title: TodoDatabase.cleanTitle(cleanTitle), changeID: made.changeID)
    }

    public func completeTask(id: Int) async throws {
        _ = try await setStatus(task: id, status: .done)
    }

    public func projects() async -> [String] {
        (try? await runOnQueue { [worker] in try worker.activeProjectNames() }) ?? []
    }

    public func undoChange(id: String) async throws {
        try await undo(changeID: id)
    }

    // MARK: Running off the cooperative thread pool

    private nonisolated func runOnQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private nonisolated func runOnQueueNonThrowing<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }

    /// A write on the serial DB queue, cache invalidation, and a debounced (or immediate) export.
    private func writing<T: Sendable>(_ body: @escaping @Sendable (ProjectStore) throws -> T) async throws -> T {
        let immediateExport = exportDebounce <= .zero
        let value = try await runOnQueue { [worker] in
            try worker.writing(writeExportImmediately: immediateExport, body)
        }
        if !immediateExport {
            scheduleExport()
        }
        return value
    }

    private func scheduleExport() {
        exportPending = true
        exportGeneration &+= 1
        let generation = exportGeneration
        exportTask?.cancel()
        let delay = exportDebounce
        exportTask = Task(priority: .utility) { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.runDebouncedExport(generation: generation)
        }
    }

    private func runDebouncedExport(generation: UInt64) async {
        guard exportPending, generation == exportGeneration else { return }
        exportPending = false
        exportTask = nil
        await runOnQueueNonThrowing { [worker] in
            worker.writeExport()
        }
    }

    // MARK: Error & shape helpers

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
        let path = TodoPlatformPaths.nativePath(for: file)
        let home = TodoPlatformPaths.homeDirectory()
        #if os(Windows)
        let normPath = path.replacingOccurrences(of: "/", with: "\\")
        let normHome = home.replacingOccurrences(of: "/", with: "\\").trimmingCharacters(in: CharacterSet(charactersIn: "\\"))
        if normPath.lowercased().hasPrefix(normHome.lowercased() + "\\") {
            return "~" + normPath.dropFirst(normHome.count)
        }
        return path
        #else
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        #endif
    }

    static func status(_ word: String) -> StepStatus { StepStatus(rawValue: word) ?? .todo }

    static func summary(_ project: StoreProject) -> ProjectSummary {
        ProjectSummary(id: Int(project.id), name: project.name, icon: project.icon, color: project.color, status: ProjectStatus(rawValue: project.status) ?? .active,
                       openCount: project.openCount, doneCount: project.doneCount, nowTitle: project.nowTitle, canStartCount: project.canStartCount)
    }

    static func step(_ step: StoreStep) -> ProjectStep {
        ProjectStep(id: Int(step.id), title: step.title, status: status(step.status), priority: step.priority, dueDate: step.dueDate, dueTime: step.dueTime,
                    sortOrder: step.sortOrder, after: step.after.map(Int.init), isIdea: step.isIdea, projectID: step.projectID.map(Int.init))
    }

    static func detail(_ detail: StoreProjectDetail) -> ProjectDetail {
        ProjectDetail(
            project: summary(detail.project),
            steps: detail.steps.map(step),
            external: detail.external.map { ExternalStep(id: Int($0.id), title: $0.title, status: status($0.status), projectName: $0.projectName) }
        )
    }

    static func sydneyDay(_ date: Date) -> String {
        Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: TodoDatabase.timeZone).string(from: date)
    }

    /// tasks.imported-<date>.json, or with -2, -3 ... when that is taken. Nothing is ever written over.
    static func freeName(in folder: URL, day: String) -> URL {
        var round = 1
        while true {
            let name = round == 1 ? "tasks.imported-\(day).json" : "tasks.imported-\(day)-\(round).json"
            let url = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: TodoPlatformPaths.nativePath(for: url)) { return url }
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

    // MARK: Queue-confined SQLite worker & cache

    /// Strictly confined to `DatabaseProjects.queue`.
    private final class Worker: @unchecked Sendable {
        let databaseURL: URL
        let home: URL
        let mayCreate: Bool
        let store: ProjectStore
        let now: @Sendable () -> Date

        private var ready = false
        private var importTried = false
        private var pendingNotice: String?
        private var snapshotCache: [Bool: ProjectsSnapshot] = [:]
        private var todayCache: (fingerprint: String, day: String, value: TodoDay)?
        var stats = Stats()

        init(databaseURL: URL, home: URL, mayCreate: Bool, store: ProjectStore, now: @escaping @Sendable () -> Date) {
            self.databaseURL = databaseURL
            self.home = home
            self.mayCreate = mayCreate
            self.store = store
            self.now = now
        }

        var exportFile: URL { home.appendingPathComponent(DatabaseProjects.exportFileName) }
        var oldFile: URL { home.appendingPathComponent(TasksFile.fileName) }

        func start() throws {
            if !ready {
                if mayCreate {
                    do { try TodoDatabase(url: databaseURL).createIfMissing() } catch { throw DatabaseProjects.mail(error, path: databaseURL) }
                } else if !FileManager.default.fileExists(atPath: TodoPlatformPaths.nativePath(for: databaseURL)) {
                    throw MailError("Your task list isn't there yet, so nothing can be shown or saved. Open the to-do bar once to make it: \(DatabaseProjects.shortPath(databaseURL))")
                }
                ready = true
            }
            if !importTried {
                importTried = true
                importOldFile()
            }
            invalidateCaches()
            writeExport()
        }

        func takeNotice() -> String? {
            defer { pendingNotice = nil }
            return pendingNotice
        }

        func prepare() throws {
            if !ready || !importTried { try start() }
        }

        func invalidateCaches() {
            snapshotCache.removeAll()
            todayCache = nil
        }

        func projectsSnapshot(includeArchived: Bool) throws -> ProjectsSnapshot {
            try prepare()
            let fp = store.database.fingerprint()
            if let cached = snapshotCache[includeArchived], cached.fingerprint == fp {
                return cached
            }
            if !includeArchived, let all = snapshotCache[true], all.fingerprint == fp {
                let visible = all.projects.filter { $0.status != .archived }
                let visibleIDs = Set(visible.map(\.id))
                let details = all.details.filter { visibleIDs.contains($0.key) }
                let derived = ProjectsSnapshot(projects: visible, details: details, loose: all.loose, fingerprint: fp)
                snapshotCache[false] = derived
                return derived
            }
            do {
                stats.snapshotReads += 1
                let raw = try store.snapshot(includeArchived: includeArchived)
                let converted = ProjectsSnapshot(
                    projects: raw.projects.map(DatabaseProjects.summary),
                    details: Dictionary(uniqueKeysWithValues: raw.details.map { (Int($0.key), DatabaseProjects.detail($0.value)) }),
                    loose: raw.loose.map(DatabaseProjects.step),
                    fingerprint: raw.fingerprint
                )
                snapshotCache[includeArchived] = converted
                return converted
            } catch {
                throw DatabaseProjects.mail(error, path: databaseURL)
            }
        }

        func project(id: Int) throws -> ProjectDetail {
            try prepare()
            let fp = store.database.fingerprint()
            if let all = snapshotCache[true], all.fingerprint == fp {
                if let detail = all.details[id] { return detail }
                throw DatabaseProjects.mail(ProjectStoreError("That project isn't there any more. Refresh and try again."), path: databaseURL)
            }
            let visible = try projectsSnapshot(includeArchived: false)
            if let detail = visible.details[id] {
                return detail
            }
            // Could be an archived project (excluded from the visible snapshot) or a missing project id.
            do {
                stats.projectFallbackReads += 1
                return DatabaseProjects.detail(try store.project(id: Int64(id)))
            } catch {
                throw DatabaseProjects.mail(error, path: databaseURL)
            }
        }

        func looseTasks() throws -> [ProjectStep] {
            try prepare()
            let fp = store.database.fingerprint()
            if let cached = snapshotCache[false], cached.fingerprint == fp {
                return cached.loose
            }
            if let cached = snapshotCache[true], cached.fingerprint == fp {
                return cached.loose
            }
            return try projectsSnapshot(includeArchived: false).loose
        }

        func today() throws -> TodoDay {
            try prepare()
            let currentNow = now()
            let fp = store.database.fingerprint()
            let dayKey = DatabaseProjects.sydneyDay(currentNow)
            if let cached = todayCache, cached.fingerprint == fp, cached.day == dayKey {
                return cached.value
            }
            do {
                stats.todayReads += 1
                let tasks = try store.today(now: currentNow).map { task in
                    TodoItem(id: Int(task.id), title: task.title, dueDate: task.dueDate, dueTime: task.dueTime, project: task.projectName,
                             inProgress: task.status == "in_progress", section: task.section, estimatedMinutes: task.estimatedMinutes)
                }
                let pile = try store.undatedTasks(now: currentNow).map { task in
                    TodoItem(id: Int(task.id), title: task.title, project: task.projectName, section: task.section,
                             estimatedMinutes: task.estimatedMinutes, untouchedDays: task.untouchedDays)
                }
                let result = TodoDay(tasks: tasks, asOf: nil, pile: TaskPile.pile(pile))
                todayCache = (fingerprint: fp, day: dayKey, value: result)
                return result
            } catch {
                throw DatabaseProjects.mail(error, path: databaseURL)
            }
        }

        func activeProjectNames() throws -> [String] {
            try prepare()
            let fp = store.database.fingerprint()
            if let cached = snapshotCache[false] ?? snapshotCache[true], cached.fingerprint == fp {
                return cached.projects
                    .filter { $0.status == .active }
                    .map(\.name)
                    .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                    .sorted()
            }
            do {
                return try store.activeProjectNames()
            } catch {
                throw DatabaseProjects.mail(error, path: databaseURL)
            }
        }

        func writing<T>(writeExportImmediately: Bool, _ body: (ProjectStore) throws -> T) throws -> T {
            try prepare()
            let value: T
            do {
                value = try body(store)
            } catch {
                throw DatabaseProjects.mail(error, path: databaseURL)
            }
            invalidateCaches()
            if writeExportImmediately {
                writeExport()
            }
            return value
        }

        func undo(changeID: String, writeExportImmediately: Bool) throws {
            try prepare()
            do {
                try store.undo(changeID: changeID)
            } catch {
                throw DatabaseProjects.mail(error, path: databaseURL)
            }
            invalidateCaches()
            if writeExportImmediately {
                writeExport()
            }
        }

        // MARK: Moving tasks.json in

        /// Once: reads tasks.json, adds all of it in one transaction, then renames the file to tasks.imported-<date>.json. A file that
        /// can't be read is left exactly as it is, and the app goes on with the database.
        private func importOldFile() {
            let file = oldFile
            guard FileManager.default.fileExists(atPath: TodoPlatformPaths.nativePath(for: file)) else { return }
            do {
                if try store.importRecord() != nil {
                    pendingNotice = "Your old tasks.json was already moved into the shared task list, so it isn't read again."
                    return
                }
            } catch {
                pendingNotice = "Your old tasks.json was left as it is, because the task list couldn't be read: \(DatabaseProjects.mail(error, path: databaseURL).message)"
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
            let target = DatabaseProjects.freeName(in: home, day: LocalTime.dayString(now()))
            let projects = world.projects.values.map { project in
                ImportedProject(fileID: project.id, name: project.name, icon: project.icon, color: project.color, status: project.status.rawValue,
                                notes: DatabaseProjects.kept(project.extra))
            }
            let tasks = world.items.values.map { item in
                ImportedTask(fileID: item.id, projectFileID: item.projectID, title: item.title, status: item.status.rawValue, priority: item.priority,
                             dueDate: item.dueDate, dueTime: item.dueTime, sortOrder: item.sortOrder, isIdea: item.isIdea, after: item.after,
                             kept: DatabaseProjects.kept(item.extra))
            }
            let topLevel = world.extra.isEmpty ? nil : (try? JSONEncoder.sorted.encode(JSONValue.object(world.extra))).map { String(decoding: $0, as: UTF8.self) }
            do {
                let outcome = try store.importTasks(projects: projects, tasks: tasks, topLevel: topLevel, movedTo: target.lastPathComponent, now: now())
                guard !outcome.alreadyImported else { return }
            } catch {
                pendingNotice = "Your old tasks.json couldn't be moved into the shared task list, so it was left as it is. \(DatabaseProjects.mail(error, path: databaseURL).message)"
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

        // MARK: The read-only export

        /// The whole list in tasks.json's shape, with "read_only": true. Written whole and swapped in, so a reader never sees half.
        func writeExport() {
            guard ready else { return }
            do {
                let all = try store.everything()
                var world = TasksWorld()
                for project in all.projects {
                    world.projects[Int(project.id)] = TasksWorld.Project(id: Int(project.id), name: project.name, icon: project.icon, color: project.color,
                                                                         status: ProjectStatus(rawValue: project.status) ?? .active)
                }
                for step in all.steps {
                    var item = TasksWorld.Item(id: Int(step.id), title: step.title, status: DatabaseProjects.status(step.status), priority: step.priority, dueDate: step.dueDate,
                                               dueTime: step.dueTime, sortOrder: step.sortOrder, isIdea: step.isIdea, projectID: step.projectID.map(Int.init),
                                               after: step.after.map(Int.init))
                    if let description = step.description, !description.isEmpty { item.extra["description"] = .string(description) }
                    world.items[item.id] = item
                }
                world.extra = ["read_only": .bool(true), "note": .string(DatabaseProjects.exportNote)]
                try PlatformPaths.writeAtomically(TasksFile.encode(world), to: exportFile)
                stats.exportWrites += 1
            } catch {
                Log.note("tasks", "the read-only export couldn't be written")
            }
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
