// Made-up projects for --demo, the stills and tests: the prototype's robot arm with its ideas, a real-sized arm build, a zine with a six-step stage, more made-up projects and loose errands, every write kept in memory with loop refusal and Undo, and a planner that answers the same way every time.
import Foundation
import WoozyMailCore

/// Woozy Todo's projects, made up and kept in memory. Every write is checked the way the engine checks it (unique names, no
/// loops) and recorded, so Undo puts back exactly what that write changed, and refuses when any of it has changed since.
final class SampleProjects: ProjectSource, @unchecked Sendable {
    private struct Project: Equatable {
        var id: Int
        var name: String
        var icon: String?
        var color: String?
        var status: ProjectStatus
    }

    private struct Item: Equatable {
        var id: Int
        var title: String
        var status: StepStatus = .todo
        var priority = "medium"
        var dueDate: String?
        var sortOrder = 0
        var isIdea = false
        var projectID: Int?
        /// The ids this task waits on.
        var after: [Int] = []
    }

    private struct World: Equatable {
        var projects: [Int: Project] = [:]
        var items: [Int: Item] = [:]
    }

    /// What one write changed: each touched project and task as it was before and after (nil when it did not exist).
    private struct Change {
        var projects: [Int: (before: Project?, after: Project?)]
        var items: [Int: (before: Item?, after: Item?)]
    }

    private let lock = NSLock()
    private var world = World()
    private var changes: [String: Change] = [:]
    private var counter = 0
    /// Makes every read fail with this reason, for the picture of Woozy Todo that cannot be read.
    var failure: String?

    init(now: Date = Date()) {
        let day = { (offset: Int) in LocalTime.dayString(now.addingTimeInterval(Double(offset) * 86_400)) }
        let projects = [
            Project(id: 1, name: "Robot arm", icon: "cpu", color: ProjectPalette.hex(0), status: .active),
            Project(id: 2, name: "Tidepool game", icon: "gamecontroller", color: ProjectPalette.hex(2), status: .active),
            Project(id: 3, name: "Fernhill rebrand", icon: "paintbrush.pointed", color: ProjectPalette.hex(1), status: .active),
            Project(id: 4, name: "Site studio", icon: "graduationcap", color: ProjectPalette.hex(3), status: .active),
            Project(id: 5, name: "Kitchen shelves", icon: "house", color: ProjectPalette.hex(4), status: .onHold),
            Project(id: 6, name: "Saltline photos", icon: "camera", color: ProjectPalette.hex(6), status: .done),
            Project(id: 7, name: "Arm build", icon: "cpu", color: ProjectPalette.hex(7), status: .active),
            Project(id: 8, name: "Zine fair", icon: "book", color: ProjectPalette.hex(5), status: .active),
        ]
        let items: [Item] = [
            // The prototype's robot arm, ids and links as drawn there.
            Item(id: 1, title: "Pick the servos", status: .done, sortOrder: 0, projectID: 1),
            Item(id: 2, title: "Order parts", status: .done, sortOrder: 1, projectID: 1, after: [1]),
            Item(id: 3, title: "Print the base and shoulder", status: .done, sortOrder: 2, projectID: 1, after: [2]),
            Item(id: 4, title: "Wire the servo driver to the Pi", status: .inProgress, priority: "high", sortOrder: 3, projectID: 1, after: [3]),
            Item(id: 5, title: "Write the inverse kinematics", sortOrder: 4, projectID: 1, after: [1]),
            Item(id: 6, title: "Calibrate each servo's range", sortOrder: 5, projectID: 1, after: [4]),
            Item(id: 7, title: "First reach test", sortOrder: 6, projectID: 1, after: [6, 5]),
            Item(id: 8, title: "Design the gripper", sortOrder: 7, projectID: 1, after: [9]),
            Item(id: 9, title: "Measure what it should lift", sortOrder: 8, projectID: 1),
            Item(id: 10, title: "Pick up a cup and put it down", dueDate: day(12), sortOrder: 9, projectID: 1, after: [7, 8]),
            Item(id: 11, title: "Mount a camera", sortOrder: 10, isIdea: true, projectID: 1),
            Item(id: 12, title: "Voice control?", sortOrder: 11, isIdea: true, projectID: 1),
            Item(id: 13, title: "Second arm", sortOrder: 12, isIdea: true, projectID: 1),
            // Tidepool game: two can start.
            Item(id: 20, title: "Sketch the tide map", status: .done, sortOrder: 0, projectID: 2),
            Item(id: 21, title: "Block out the pool level", status: .done, sortOrder: 1, projectID: 2, after: [20]),
            Item(id: 22, title: "Script the crab chase", sortOrder: 2, projectID: 2, after: [21]),
            Item(id: 23, title: "Make the shell pickups", sortOrder: 3, projectID: 2, after: [21]),
            Item(id: 24, title: "Playtest build", sortOrder: 4, projectID: 2, after: [22, 23]),
            Item(id: 25, title: "Ship the first update", dueDate: day(20), sortOrder: 5, projectID: 2, after: [24]),
            Item(id: 26, title: "Leaderboard", sortOrder: 6, isIdea: true, projectID: 2),
            // Fernhill rebrand: the signage proof is out with the client.
            Item(id: 30, title: "Moodboard", status: .done, sortOrder: 0, projectID: 3),
            Item(id: 31, title: "Logo sketches", status: .done, sortOrder: 1, projectID: 3, after: [30]),
            Item(id: 32, title: "Signage proof", status: .inProgress, priority: "high", dueDate: day(2), sortOrder: 2, projectID: 3, after: [31]),
            Item(id: 33, title: "Print the signage", sortOrder: 3, projectID: 3, after: [32]),
            Item(id: 34, title: "Write the brand guide", sortOrder: 4, projectID: 3, after: [31]),
            Item(id: 35, title: "Hand over the files", sortOrder: 5, projectID: 3, after: [33, 34]),
            // Site studio: one step waits on an errand in no project, drawn as an entry stub.
            Item(id: 40, title: "Visit the site", status: .done, sortOrder: 0, projectID: 4),
            Item(id: 41, title: "Site analysis", status: .inProgress, dueDate: day(3), sortOrder: 1, projectID: 4, after: [40]),
            Item(id: 42, title: "Read the precedent studies", sortOrder: 2, projectID: 4, after: [52]),
            Item(id: 43, title: "Draft the site boards", sortOrder: 3, projectID: 4, after: [41, 42]),
            Item(id: 44, title: "Hand in the boards", priority: "high", dueDate: day(9), sortOrder: 4, projectID: 4, after: [43]),
            // Kitchen shelves, on hold.
            Item(id: 60, title: "Measure the wall", status: .done, sortOrder: 0, projectID: 5),
            Item(id: 61, title: "Buy the brackets", sortOrder: 1, projectID: 5, after: [60]),
            Item(id: 62, title: "Put the shelves up", sortOrder: 2, projectID: 5, after: [61]),
            // Saltline photos, done.
            Item(id: 70, title: "Shoot the Saltline set", status: .done, sortOrder: 0, projectID: 6),
            Item(id: 71, title: "Edit and send the photos", status: .done, sortOrder: 1, projectID: 6, after: [70]),
            // Arm build: a real-sized project (16 steps, four lanes' worth of side chains, long titles), nothing done yet.
            Item(id: 450, title: "Print the Lego test piece to check printer sizing", sortOrder: 0, projectID: 7),
            Item(id: 451, title: "Print the follower arm parts", sortOrder: 1, projectID: 7, after: [450]),
            Item(id: 452, title: "Order 6 follower servos (12V 30 kg ST3215)", sortOrder: 2, projectID: 7),
            Item(id: 453, title: "Order 2 servo control boards", sortOrder: 3, projectID: 7),
            Item(id: 454, title: "Buy power supplies, USB-C cables, clamps and screwdrivers", sortOrder: 4, projectID: 7, after: [453]),
            Item(id: 455, title: "Set the follower servo IDs and centre them", sortOrder: 5, projectID: 7, after: [452, 453, 454]),
            Item(id: 456, title: "Assemble the follower arm", sortOrder: 6, projectID: 7, after: [451, 455]),
            Item(id: 457, title: "Install LeRobot and calibrate the follower", sortOrder: 7, projectID: 7, after: [456]),
            Item(id: 458, title: "Order 6 leader servos from Feetech (1 / 2 / 3 gear split)", sortOrder: 8, projectID: 7),
            Item(id: 459, title: "Print the leader arm parts", sortOrder: 9, projectID: 7, after: [450]),
            Item(id: 460, title: "Set the leader servo IDs and centre them", sortOrder: 10, projectID: 7, after: [453, 454, 458]),
            Item(id: 461, title: "Assemble the leader arm", sortOrder: 11, projectID: 7, after: [459, 460]),
            Item(id: 462, title: "Teleoperate: follower copies the leader", sortOrder: 12, projectID: 7, after: [457, 461]),
            Item(id: 463, title: "Get a webcam for recording demos", sortOrder: 13, projectID: 7),
            Item(id: 464, title: "Record demos of one simple task", sortOrder: 14, projectID: 7, after: [462, 463]),
            Item(id: 465, title: "Train a policy and let the arm do the task itself", sortOrder: 15, projectID: 7, after: [464]),
            Item(id: 466, title: "Feel-through gripper with touch feedback", sortOrder: 16, isIdea: true, projectID: 7),
            Item(id: 467, title: "Camera hand tracking as a second way to drive it", sortOrder: 17, isIdea: true, projectID: 7),
            Item(id: 468, title: "Handheld gripper for recording demos (UMI style)", sortOrder: 18, isIdea: true, projectID: 7),
            // Zine fair: six spreads drawn side by side, one stage on the flow, between the theme and the printing.
            Item(id: 480, title: "Pick the zine's theme", status: .done, sortOrder: 0, projectID: 8),
            Item(id: 481, title: "Draw the cover spread", status: .done, sortOrder: 1, projectID: 8, after: [480]),
            Item(id: 482, title: "Draw the tide map spread", status: .inProgress, sortOrder: 2, projectID: 8, after: [480]),
            Item(id: 483, title: "Draw the recipe spread", sortOrder: 3, projectID: 8, after: [480]),
            Item(id: 484, title: "Draw the comic spread", sortOrder: 4, projectID: 8, after: [480]),
            Item(id: 485, title: "Draw the interview spread", sortOrder: 5, projectID: 8, after: [480]),
            Item(id: 486, title: "Draw the back page", sortOrder: 6, projectID: 8, after: [480]),
            Item(id: 487, title: "Print and fold 50 copies", dueDate: day(10), sortOrder: 7, projectID: 8, after: [481, 482, 483, 484, 485, 486]),
            Item(id: 488, title: "Sell them at the zine fair", dueDate: day(14), sortOrder: 8, projectID: 8, after: [487]),
            // Not in a project.
            Item(id: 50, title: "Pick up dry cleaning", dueDate: day(0), sortOrder: 0),
            Item(id: 52, title: "Renew the library card", sortOrder: 1),
            Item(id: 53, title: "Reply to Jonah about the Saltline photos", sortOrder: 2),
            Item(id: 54, title: "Water the plants", dueDate: day(0), sortOrder: 3),
            Item(id: 55, title: "Return the desk lamp", sortOrder: 4),
        ]
        world.projects = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        world.items = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    }

    // MARK: Reading

    func projects(includeArchived: Bool) async throws -> [ProjectSummary] {
        try read { world in
            let order: [ProjectStatus] = [.active, .onHold, .done, .archived]
            return world.projects.values
                .filter { includeArchived || $0.status != .archived }
                .sorted { (order.firstIndex(of: $0.status) ?? 0, $0.name.lowercased()) < (order.firstIndex(of: $1.status) ?? 0, $1.name.lowercased()) }
                .map { Self.summary($0, world: world) }
        }
    }

    func project(id: Int) async throws -> ProjectDetail {
        try read { world in
            guard let project = world.projects[id] else { throw MailError("There is no project \(id).") }
            let items = world.items.values.filter { $0.projectID == id }.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
            let inside = Set(items.map(\.id))
            let outside = Set(items.flatMap(\.after)).subtracting(inside).sorted()
            let external = outside.compactMap { other -> ExternalStep? in
                guard let item = world.items[other] else { return nil }
                return ExternalStep(id: item.id, title: item.title, status: item.status, projectName: item.projectID.flatMap { world.projects[$0]?.name })
            }
            return ProjectDetail(project: Self.summary(project, world: world), steps: items.map { Self.step($0, world: world) }, external: external)
        }
    }

    func looseTasks() async throws -> [ProjectStep] {
        try read { world in
            world.items.values.filter { $0.projectID == nil && ($0.status == .todo || $0.status == .inProgress) }
                .sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
                .map { Self.step($0, world: world) }
        }
    }

    // MARK: Writing

    func createProject(name: String, icon: String?, color: String?, fromTask: Int?) async throws -> ProjectSummary {
        try write { world in
            var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if let fromTask {
                guard let task = world.items[fromTask] else { throw MailError("There is no task \(fromTask).") }
                if name.isEmpty { name = task.title }
            }
            guard !name.isEmpty else { throw MailError("A project needs a name.") }
            guard !world.projects.values.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
                throw MailError("There is already a project called \(name).")
            }
            let id = (world.projects.keys.max() ?? 0) + 1
            world.projects[id] = Project(id: id, name: name, icon: icon, color: color, status: .active)
            if let fromTask { world.items[fromTask]?.projectID = id }
            return Self.summary(world.projects[id]!, world: world)
        }.result
    }

    func updateProject(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) async throws -> String? {
        try write { world in
            guard var project = world.projects[id] else { throw MailError("There is no project \(id).") }
            if let name {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw MailError("A project needs a name.") }
                if world.projects.values.contains(where: { $0.id != id && $0.name.lowercased() == trimmed.lowercased() }) {
                    throw MailError("There is already a project called \(trimmed).")
                }
                project.name = trimmed
            }
            if let icon { project.icon = icon }
            if let color { project.color = color }
            if let status { project.status = status }
            world.projects[id] = project
        }.changeID
    }

    func dissolveProject(id: Int) async throws -> String? {
        try write { world in
            guard world.projects[id] != nil else { throw MailError("There is no project \(id).") }
            for (key, item) in world.items where item.projectID == id && (item.status == .todo || item.status == .inProgress) {
                world.items[key]?.projectID = nil
                world.items[key]?.isIdea = false
            }
            world.projects[id]?.status = .archived
        }.changeID
    }

    func addStep(projectID: Int?, title: String, after: [Int], idea: Bool) async throws -> CreatedTask {
        let made = try write { world -> Item in
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw MailError("A step needs a title.") }
            if let projectID, world.projects[projectID] == nil { throw MailError("There is no project \(projectID).") }
            for other in after where world.items[other] == nil { throw MailError("There is no task \(other).") }
            let id = (world.items.keys.max() ?? 0) + 1
            let order = (world.items.values.filter { $0.projectID == projectID }.map(\.sortOrder).max() ?? -1) + 1
            let item = Item(id: id, title: title, sortOrder: order, isIdea: idea, projectID: projectID, after: Array(Set(after)).sorted())
            world.items[id] = item
            return item
        }
        return CreatedTask(id: made.result.id, title: made.result.title, changeID: made.changeID)
    }

    func moveTask(id: Int, toProject projectID: Int?) async throws -> String? {
        try write { world in
            guard world.items[id] != nil else { throw MailError("There is no task \(id).") }
            if let projectID, world.projects[projectID] == nil { throw MailError("There is no project \(projectID).") }
            world.items[id]?.projectID = projectID
            if projectID == nil { world.items[id]?.isIdea = false }
        }.changeID
    }

    func addDependency(task: Int, after: Int) async throws -> String? {
        try write { world in
            guard task != after else { throw MailError("A step can't wait on itself.") }
            guard let waiting = world.items[task], world.items[after] != nil else { throw MailError("There is no such task.") }
            guard !waiting.after.contains(after) else { return }
            if Self.waits(after, on: task, in: world) {
                throw MailError("That would make a loop: \(world.items[after]!.title) already waits on \(waiting.title).")
            }
            world.items[task]?.after = (waiting.after + [after]).sorted()
        }.changeID
    }

    func removeDependency(task: Int, after: Int) async throws -> String? {
        try write { world in
            guard world.items[task] != nil else { throw MailError("There is no task \(task).") }
            world.items[task]?.after.removeAll { $0 == after }
        }.changeID
    }

    func setStatus(task: Int, status: StepStatus) async throws -> String? {
        guard status != .skipped else { throw MailError("A step can only be to do, doing now or done here.") }
        return try write { world in
            guard world.items[task] != nil else { throw MailError("There is no task \(task).") }
            world.items[task]?.status = status
        }.changeID
    }

    func setIdea(task: Int, idea: Bool) async throws -> String? {
        try write { world in
            guard world.items[task] != nil else { throw MailError("There is no task \(task).") }
            world.items[task]?.isIdea = idea
        }.changeID
    }

    func rename(task: Int, title: String) async throws -> String? {
        try write { world in
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw MailError("A step needs a title.") }
            guard world.items[task] != nil else { throw MailError("There is no task \(task).") }
            world.items[task]?.title = title
        }.changeID
    }

    func setDue(task: Int, day: String?) async throws -> String? {
        try write { world in
            guard world.items[task] != nil else { throw MailError("There is no task \(task).") }
            if let day, LocalTime.date(fromDay: day) == nil { throw MailError("A due date must be a real day, like 2026-12-09.") }
            world.items[task]?.dueDate = day
        }.changeID
    }

    func reorder(ids: [Int]) async throws -> String? {
        try write { world in
            for (index, id) in ids.enumerated() where world.items[id] != nil { world.items[id]?.sortOrder = index }
        }.changeID
    }

    func applyPlan(add: [StepLink], remove: [StepLink], order: [Int]) async throws -> String? {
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

    func undo(changeID: String) async throws {
        try lock.withLock {
            guard let change = changes[changeID] else { throw MailError("That change isn't known.") }
            let moved = change.projects.contains { world.projects[$0.key] != $0.value.after }
                || change.items.contains { world.items[$0.key] != $0.value.after }
            guard !moved else { throw MailError("That has changed since, so it can't be undone.") }
            for (id, pair) in change.projects { world.projects[id] = pair.before }
            for (id, pair) in change.items { world.items[id] = pair.before }
            changes[changeID] = nil
        }
    }

    // MARK: Helpers

    private func read<T>(_ body: (World) throws -> T) throws -> T {
        try lock.withLock {
            if let failure { throw MailError(failure) }
            return try body(world)
        }
    }

    /// Runs one write on a copy, and keeps it only when it went through. A write that changed nothing has no change id.
    private func write<T>(_ body: (inout World) throws -> T) throws -> (result: T, changeID: String?) {
        try lock.withLock {
            var next = world
            let result = try body(&next)
            let before = world
            let projectIDs = Set(before.projects.keys).union(next.projects.keys).filter { before.projects[$0] != next.projects[$0] }
            let itemIDs = Set(before.items.keys).union(next.items.keys).filter { before.items[$0] != next.items[$0] }
            guard !projectIDs.isEmpty || !itemIDs.isEmpty else { return (result, nil) }
            world = next
            counter += 1
            let id = "sample-\(counter)"
            changes[id] = Change(projects: Dictionary(uniqueKeysWithValues: projectIDs.map { ($0, (before.projects[$0], next.projects[$0])) }),
                                 items: Dictionary(uniqueKeysWithValues: itemIDs.map { ($0, (before.items[$0], next.items[$0])) }))
            return (result, id)
        }
    }

    /// True when `task` waits, directly or further back, on `other`.
    private static func waits(_ task: Int, on other: Int, in world: World) -> Bool {
        var seen: Set<Int> = []
        var stack = [task]
        while let next = stack.popLast() {
            if next == other { return true }
            guard seen.insert(next).inserted else { continue }
            stack += world.items[next]?.after ?? []
        }
        return false
    }

    private static func isOpen(_ item: Item) -> Bool { item.status == .todo || item.status == .inProgress }

    private static func step(_ item: Item, world: World) -> ProjectStep {
        ProjectStep(id: item.id, title: item.title, status: item.status, priority: item.priority, dueDate: item.dueDate, sortOrder: item.sortOrder,
                    after: item.after.filter { world.items[$0] != nil }, isIdea: item.isIdea, projectID: item.projectID)
    }

    /// The counts the engine works out: ideas are left out, and only a step not yet started counts as one that can start.
    private static func summary(_ project: Project, world: World) -> ProjectSummary {
        let steps = world.items.values.filter { $0.projectID == project.id && !$0.isIdea }
        let settled: (Int) -> Bool = { id in
            guard let other = world.items[id] else { return true }
            return other.status == .done || other.status == .skipped
        }
        let canStart = steps.filter { $0.status == .todo && $0.after.allSatisfy(settled) }.count
        let now = steps.filter { $0.status == .inProgress }.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }.first?.title
        return ProjectSummary(id: project.id, name: project.name, icon: project.icon, color: project.color, status: project.status,
                              openCount: steps.filter(isOpen).count, doneCount: steps.filter { $0.status == .done }.count,
                              nowTitle: now, canStartCount: canStart)
    }
}

/// The demo's planner: no model, the same answer every time. The order puts a step in progress first, then whatever unblocks
/// the most, never before a step it waits on.
struct SampleProjectPlanner: ProjectPlanning {
    var isAvailable: Bool { true }

    func proposeOrder(project: ProjectDetail) async throws -> PlanProposal {
        let open = project.steps.filter { $0.isOpen && !$0.isIdea }
        guard !open.isEmpty else { throw MailError("Nothing in \(project.project.name) is left to sort.") }
        let ids = Set(open.map(\.id))
        let unlocks = Dictionary(grouping: open.flatMap { step in step.after.filter(ids.contains).map { ($0, step.id) } }, by: \.0).mapValues(\.count)
        var placed: [Int] = []
        var left = open
        while !left.isEmpty {
            let ready = left.filter { step in step.after.allSatisfy { !ids.contains($0) || placed.contains($0) } }
            let pool = ready.isEmpty ? left : ready
            let pick = pool.min { a, b in
                let key = { (s: ProjectStep) in (s.status == .inProgress ? 0 : 1, -(unlocks[s.id] ?? 0), s.sortOrder, s.id) }
                return key(a) < key(b)
            }!
            placed.append(pick.id)
            left.removeAll { $0.id == pick.id }
        }
        let first = open.first { $0.id == placed.first }
        let title = first?.title ?? ""
        // Say why it is first truthfully: a step under way leads because it is under way, not because it unblocks the most.
        let reason = if placed.count <= 1 {
            "Only one step is open."
        } else if first?.status == .inProgress {
            "\(title) is under way, so it stays first. Steps that don't wait on each other can run side by side."
        } else {
            "\(title) unblocks the most of what can start, so it goes first. Steps that don't wait on each other can run side by side."
        }
        return PlanProposal(order: placed, reason: reason)
    }

    func proposeSteps(name: String, goal: String) async throws -> [ProposedStep] {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw MailError("A project needs a name to plan.") }
        return [
            ProposedStep(title: "Write down what done looks like", after: []),
            ProposedStep(title: "List what you need", after: [0]),
            ProposedStep(title: "Get what you need", after: [1]),
            ProposedStep(title: "Make a first version", after: [2]),
            ProposedStep(title: "Try it and fix what breaks", after: [3]),
        ]
    }
}
