// The Tasks screen and the Today list without Woozy Todo: projects, steps and loose tasks kept in one tasks.json in the app's folder, with the engine's rules (unique names, no loops), Undo, and edits made to the file by hand or by an agent picked up on the next read.
import Foundation

/// Projects and tasks in one JSON file (see docs/TASKS-FILE.md). Every read first checks whether the file changed on disk and
/// reads it again if so; every write does the same first, so an edit made outside the app is never written over. A file that
/// can't be read is left exactly as it is and every call says why. Undo keeps the last `undoLimit` changes in memory only: a
/// change made before the app last started can't be undone, and Undo refuses when anything it would put back has changed since.
public actor LocalProjects: ProjectSource, TaskListSource {
    public static let fileName = "tasks.json"
    public static let undoLimit = 50

    public nonisolated let file: URL
    private var world = TasksWorld()
    /// The file as last read or written: (modified, size, file number). Nil when there was no file.
    private var stamp: Stamp?
    private var broken: String?
    private var changes: [String: Change] = [:]
    private var changeOrder: [String] = []
    private var counter = 0
    private let session = String(UUID().uuidString.prefix(6)).lowercased()

    private struct Stamp: Equatable {
        var modified: Date?
        var size: Int?
        var number: Int?
    }

    /// What one write changed: each touched project and task as it was before and after (nil when it did not exist).
    private struct Change {
        var projects: [Int: Pair<TasksWorld.Project>]
        var items: [Int: Pair<TasksWorld.Item>]
    }

    private struct Pair<T> {
        var before: T?
        var after: T?
    }

    public init(file: URL) {
        self.file = file
    }

    /// tasks.json in the given folder.
    public init(home: URL) {
        self.init(file: home.appendingPathComponent(Self.fileName))
    }

    // MARK: Reading

    public func projects(includeArchived: Bool) async throws -> [ProjectSummary] {
        let world = try current()
        let order: [ProjectStatus] = [.active, .onHold, .done, .archived]
        return world.projects.values
            .filter { includeArchived || $0.status != .archived }
            .sorted { (order.firstIndex(of: $0.status) ?? 0, $0.name.lowercased(), $0.id) < (order.firstIndex(of: $1.status) ?? 0, $1.name.lowercased(), $1.id) }
            .map { Self.summary($0, world: world) }
    }

    public func project(id: Int) async throws -> ProjectDetail {
        let world = try current()
        guard let project = world.projects[id] else { throw MailError("That project isn't there any more. Refresh and try again.") }
        let items = world.items.values.filter { $0.projectID == id }.sorted(by: Self.treeOrder)
        let inside = Set(items.map(\.id))
        let outside = Set(items.flatMap(\.after)).subtracting(inside).sorted()
        let external = outside.compactMap { other -> ExternalStep? in
            guard let item = world.items[other] else { return nil }
            return ExternalStep(id: item.id, title: item.title, status: item.status, projectName: item.projectID.flatMap { world.projects[$0]?.name })
        }
        return ProjectDetail(project: Self.summary(project, world: world), steps: items.map { Self.step($0, world: world) }, external: external)
    }

    public func looseTasks() async throws -> [ProjectStep] {
        let world = try current()
        return world.items.values.filter { $0.projectID == nil && Self.isOpen($0) }.sorted(by: Self.treeOrder).map { Self.step($0, world: world) }
    }

    // MARK: Writing projects

    public func createProject(name: String, icon: String?, color: String?, fromTask: Int?) async throws -> ProjectSummary {
        try write { world in
            var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if let fromTask {
                guard let task = world.items[fromTask] else { throw Self.noTask }
                if name.isEmpty { name = task.title }
            }
            guard !name.isEmpty else { throw MailError("A project needs a name.") }
            try Self.checkName(name, except: nil, in: world)
            let id = (world.projects.keys.max() ?? 0) + 1
            world.projects[id] = TasksWorld.Project(id: id, name: name, icon: icon, color: color, status: .active)
            if let fromTask {
                // The task becomes the project's goal: it moves in, on the tree.
                world.items[fromTask]?.projectID = id
                world.items[fromTask]?.isIdea = false
            }
            return Self.summary(world.projects[id]!, world: world)
        }.result
    }

    public func updateProject(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) async throws -> String? {
        try write { world in
            guard var project = world.projects[id] else { throw Self.noProject }
            if let name {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw MailError("A project needs a name.") }
                try Self.checkName(trimmed, except: id, in: world)
                project.name = trimmed
            }
            if let icon { project.icon = icon }
            if let color { project.color = color }
            if let status { project.status = status }
            world.projects[id] = project
        }.changeID
    }

    public func dissolveProject(id: Int) async throws -> String? {
        try write { world in
            guard world.projects[id] != nil else { throw Self.noProject }
            // Open tasks go back to the plain list with their links; done ones stay with the archived project.
            for (key, item) in world.items where item.projectID == id && Self.isOpen(item) {
                world.items[key]?.projectID = nil
                world.items[key]?.isIdea = false
            }
            world.projects[id]?.status = .archived
        }.changeID
    }

    // MARK: Writing steps

    public func addStep(projectID: Int?, title: String, after: [Int], idea: Bool) async throws -> CreatedTask {
        let made = try write { world -> TasksWorld.Item in
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw MailError("A step needs a title.") }
            if let projectID, world.projects[projectID] == nil { throw Self.noProject }
            for other in after where world.items[other] == nil { throw Self.noTask }
            let id = (world.items.keys.max() ?? 0) + 1
            let order = (world.items.values.filter { $0.projectID == projectID }.map(\.sortOrder).max() ?? -1) + 1
            let item = TasksWorld.Item(id: id, title: title, sortOrder: order, isIdea: idea, projectID: projectID, after: Array(Set(after)).sorted())
            world.items[id] = item
            return item
        }
        return CreatedTask(id: made.result.id, title: made.result.title, changeID: made.changeID)
    }

    public func moveTask(id: Int, toProject projectID: Int?) async throws -> String? {
        try write { world in
            guard world.items[id] != nil else { throw Self.noTask }
            if let projectID, world.projects[projectID] == nil { throw Self.noProject }
            world.items[id]?.projectID = projectID
            if projectID == nil { world.items[id]?.isIdea = false }
        }.changeID
    }

    public func addDependency(task: Int, after: Int) async throws -> String? {
        try write { world in
            guard task != after else { throw MailError("A step can't wait on itself.") }
            guard let waiting = world.items[task], let other = world.items[after] else { throw Self.noTask }
            guard !waiting.after.contains(after) else { return }
            if Self.waits(after, on: task, in: world) {
                throw MailError("That would make a loop: \(other.title) already waits on \(waiting.title).")
            }
            world.items[task]?.after = (waiting.after + [after]).sorted()
        }.changeID
    }

    public func removeDependency(task: Int, after: Int) async throws -> String? {
        try write { world in
            guard world.items[task] != nil else { throw Self.noTask }
            world.items[task]?.after.removeAll { $0 == after }
        }.changeID
    }

    public func setStatus(task: Int, status: StepStatus) async throws -> String? {
        guard status != .skipped else { throw MailError("Skipping a step isn't something Woozy Mail does.") }
        return try write { world in
            guard world.items[task] != nil else { throw Self.noTask }
            world.items[task]?.status = status
        }.changeID
    }

    public func setIdea(task: Int, idea: Bool) async throws -> String? {
        try write { world in
            guard world.items[task] != nil else { throw Self.noTask }
            world.items[task]?.isIdea = idea
        }.changeID
    }

    public func rename(task: Int, title: String) async throws -> String? {
        try write { world in
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw MailError("A step needs a title.") }
            guard world.items[task] != nil else { throw Self.noTask }
            world.items[task]?.title = title
        }.changeID
    }

    public func reorder(ids: [Int]) async throws -> String? {
        try write { world in
            for (index, id) in ids.enumerated() where world.items[id] != nil { world.items[id]?.sortOrder = index }
        }.changeID
    }

    public func applyPlan(add: [StepLink], remove: [StepLink], order: [Int]) async throws -> String? {
        try write { world in
            for link in remove { world.items[link.task]?.after.removeAll { $0 == link.after } }
            for link in add {
                guard link.task != link.after, world.items[link.task] != nil, world.items[link.after] != nil else {
                    throw MailError("The plan names a step that isn't there.")
                }
                if !(world.items[link.task]?.after.contains(link.after) ?? true) { world.items[link.task]?.after.append(link.after) }
                world.items[link.task]?.after.sort()
            }
            // Checked once the whole plan is in: no step may end up waiting on itself.
            for link in add where Self.waits(link.after, on: link.task, in: world) {
                throw MailError("That would make a loop: \(world.items[link.after]!.title) already waits on \(world.items[link.task]!.title).")
            }
            for (index, id) in order.enumerated() where world.items[id] != nil { world.items[id]?.sortOrder = index }
        }.changeID
    }

    /// Puts back exactly what that change touched, as one more save. Refuses when any of it has changed since, here or in the file.
    public func undo(changeID: String) async throws {
        guard let change = changes[changeID] else { throw MailError("That change can't be undone any more.") }
        _ = try write(recorded: false) { world in
            let moved = change.projects.contains { world.projects[$0.key] != $0.value.after }
                || change.items.contains { world.items[$0.key] != $0.value.after }
            guard !moved else { throw MailError("That has changed since, so it can't be undone.") }
            for (id, pair) in change.projects { world.projects[id] = pair.before }
            for (id, pair) in change.items { world.items[id] = pair.before }
        }
        // Undoing is not itself undoable, and the same change can't be undone twice.
        forget(changeID)
    }

    // MARK: The Today list

    /// The open tasks in no project, in their order. The file has no "as of": it is always current.
    public func today() async throws -> TodoDay {
        let world = try current()
        let tasks = world.items.values.filter { $0.projectID == nil && Self.isOpen($0) }.sorted(by: Self.treeOrder).map { item in
            TodoItem(id: item.id, title: item.title, dueDate: item.dueDate, dueTime: item.dueTime, inProgress: item.status == .inProgress)
        }
        return TodoDay(tasks: tasks, asOf: nil)
    }

    public func complete(id: Int) async throws -> String? {
        try await setStatus(task: id, status: .done)
    }

    public func add(title: String) async throws -> CreatedTask {
        try await addStep(projectID: nil, title: title, after: [], idea: false)
    }

    // MARK: The file

    /// The world as the file has it now: read again when the file changed since it was last read or written.
    private func current() throws -> TasksWorld {
        let now = Self.stamp(of: file)
        if now != stamp {
            stamp = now
            broken = nil
            if now == nil {
                world = TasksWorld()
            } else {
                do {
                    let data = try Data(contentsOf: file)
                    world = try TasksFile.decode(data)
                } catch {
                    let why = (error as? MailError)?.message ?? error.localizedDescription
                    broken = "Your tasks file can't be read, so it was left as it is. \(why) Fix it, or move it away to start a new one: \(Self.shortPath(file))"
                }
            }
        }
        if let broken { throw MailError(broken) }
        return world
    }

    /// Runs one write on the file's current world and saves it only when it went through and changed something. A write that
    /// changed nothing has no change id and leaves the file alone.
    private func write<T>(recorded: Bool = true, _ body: (inout TasksWorld) throws -> T) throws -> (result: T, changeID: String?) {
        let before = try current()
        var next = before
        let result = try body(&next)
        let projectIDs = Set(before.projects.keys).union(next.projects.keys).filter { before.projects[$0] != next.projects[$0] }
        let itemIDs = Set(before.items.keys).union(next.items.keys).filter { before.items[$0] != next.items[$0] }
        guard !projectIDs.isEmpty || !itemIDs.isEmpty else { return (result, nil) }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try TasksFile.encode(next).write(to: file, options: .atomic)
        } catch {
            throw MailError("Your tasks file couldn't be saved, so nothing changed: \(error.localizedDescription)")
        }
        world = next
        stamp = Self.stamp(of: file)
        guard recorded else { return (result, nil) }
        counter += 1
        let id = "local-\(session)-\(counter)"
        changes[id] = Change(projects: Dictionary(uniqueKeysWithValues: projectIDs.map { ($0, Pair(before: before.projects[$0], after: next.projects[$0])) }),
                             items: Dictionary(uniqueKeysWithValues: itemIDs.map { ($0, Pair(before: before.items[$0], after: next.items[$0])) }))
        changeOrder.append(id)
        while changeOrder.count > Self.undoLimit { changes[changeOrder.removeFirst()] = nil }
        return (result, id)
    }

    private func forget(_ id: String) {
        changes[id] = nil
        changeOrder.removeAll { $0 == id }
    }

    private static func stamp(of file: URL) -> Stamp? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) else { return nil }
        return Stamp(modified: attributes[.modificationDate] as? Date, size: (attributes[.size] as? NSNumber)?.intValue,
                     number: (attributes[.systemFileNumber] as? NSNumber)?.intValue)
    }

    private static func shortPath(_ file: URL) -> String {
        let home = NSHomeDirectory()
        return file.path.hasPrefix(home + "/") ? "~" + file.path.dropFirst(home.count) : file.path
    }

    // MARK: Rules

    private static let noTask = MailError("That task isn't there any more. Refresh and try again.")
    private static let noProject = MailError("That project isn't there any more. Refresh and try again.")

    private static func checkName(_ name: String, except id: Int?, in world: TasksWorld) throws {
        if world.projects.values.contains(where: { $0.id != id && $0.name.lowercased() == name.lowercased() }) {
            throw MailError("There is already a project called \(name).")
        }
    }

    /// True when `task` waits, directly or further back, on `other`.
    private static func waits(_ task: Int, on other: Int, in world: TasksWorld) -> Bool {
        var seen: Set<Int> = []
        var stack = [task]
        while let next = stack.popLast() {
            if next == other { return true }
            guard seen.insert(next).inserted else { continue }
            stack += world.items[next]?.after ?? []
        }
        return false
    }

    private static func isOpen(_ item: TasksWorld.Item) -> Bool { item.status == .todo || item.status == .inProgress }

    private static func treeOrder(_ a: TasksWorld.Item, _ b: TasksWorld.Item) -> Bool { (a.sortOrder, a.id) < (b.sortOrder, b.id) }

    private static func step(_ item: TasksWorld.Item, world: TasksWorld) -> ProjectStep {
        ProjectStep(id: item.id, title: item.title, status: item.status, priority: item.priority, dueDate: item.dueDate, dueTime: item.dueTime,
                    sortOrder: item.sortOrder, after: item.after.filter { $0 != item.id && world.items[$0] != nil }, isIdea: item.isIdea,
                    projectID: item.projectID)
    }

    /// The counts the engine works out: ideas are left out, and only a step not yet started counts as one that can start.
    private static func summary(_ project: TasksWorld.Project, world: TasksWorld) -> ProjectSummary {
        let steps = world.items.values.filter { $0.projectID == project.id && !$0.isIdea }
        let settled: (Int) -> Bool = { id in
            guard let other = world.items[id] else { return true }
            return other.status == .done || other.status == .skipped
        }
        let canStart = steps.filter { $0.status == .todo && $0.after.allSatisfy(settled) }.count
        let now = steps.filter { $0.status == .inProgress }.sorted(by: treeOrder).first?.title
        return ProjectSummary(id: project.id, name: project.name, icon: project.icon, color: project.color, status: project.status,
                              openCount: steps.filter(isOpen).count, doneCount: steps.filter { $0.status == .done }.count,
                              nowTitle: now, canStartCount: canStart)
    }
}

// MARK: Make task from an email

/// The email's Make task, Mark done and Undo, on the same file: so they work without Woozy Todo.
extension LocalProjects: TodoBridge {
    public func isAvailable() async -> Bool { true }

    /// The task goes into the named project when there is one by that name, else into no project. The email's link and
    /// sender are kept on the task as "link" and "from", so a person or an agent reading the file can get back to the email.
    public func addTask(_ task: NewTask) async throws -> CreatedTask {
        let made = try write { world -> TasksWorld.Item in
            let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw MailError("A task needs a title.") }
            let projectID = task.project.flatMap { name in
                world.projects.values.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.id
            }
            let id = (world.items.keys.max() ?? 0) + 1
            let order = (world.items.values.filter { $0.projectID == projectID }.map(\.sortOrder).max() ?? -1) + 1
            var item = TasksWorld.Item(id: id, title: title, sortOrder: order, projectID: projectID)
            item.priority = task.priority.rawValue
            item.dueDate = task.deadline?.date
            item.dueTime = task.deadline?.time
            if let link = task.threadURL { item.extra["link"] = .string(link.absoluteString) }
            if !task.senderLine.isEmpty { item.extra["from"] = .string(task.senderLine) }
            world.items[id] = item
            return item
        }
        return CreatedTask(id: made.result.id, title: made.result.title, changeID: made.changeID)
    }

    public func completeTask(id: Int) async throws {
        _ = try await setStatus(task: id, status: .done)
    }

    /// The names of the projects still in use, for the Make task picker.
    public func projects() async -> [String] {
        ((try? current())?.projects.values.filter { $0.status == .active }.map(\.name) ?? []).sorted()
    }

    public func undoChange(id: String) async throws {
        try await undo(changeID: id)
    }
}
