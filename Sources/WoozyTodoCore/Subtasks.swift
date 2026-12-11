// Subtask rules with no I/O: the one-level nesting rules, placing subtasks under their parents in each lane, parent counts, and drop targets.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - The one-level rules

/// Why a nest or un-nest was refused. Each says so in a short line under the row, and nothing is written.
public enum NestRefusal: String, Equatable, Sendable {
    case itself
    case ownSubtask
    case hasSubtasks
    case alreadyThere
    /// The write was asked to nest under a task that is itself a subtask. The panel redirects to that task's parent before it gets here.
    case parentIsSubtask
    case notSubtask
    case nothingAbove

    public var message: String {
        switch self {
        case .itself: "A task can’t be its own subtask."
        case .ownSubtask: "That’s one of its own subtasks."
        case .hasSubtasks: "It has subtasks of its own, so it can’t be one."
        case .alreadyThere: "It’s already a subtask of that task."
        case .parentIsSubtask: "That task is a subtask, so it can’t have its own."
        case .notSubtask: "It isn’t a subtask."
        case .nothingAbove: "There’s no task above it to go under."
        }
    }
}

public enum NestDecision: Equatable, Sendable {
    case nest(under: Int64)
    case refused(NestRefusal)
}

/// Dropping `task` on `target`, given which open tasks are subtasks of which (`parentOf`, open subtasks only). A drop on a subtask
/// nests under that subtask's parent instead, since there's only one level.
public func nestDecision(task: Int64, onto target: Int64, parentOf: [Int64: Int64]) -> NestDecision {
    if task == target { return .refused(.itself) }
    if parentOf[target] == task { return .refused(.ownSubtask) }
    let parent = parentOf[target] ?? target
    if parent == task { return .refused(.itself) }
    if parentOf.values.contains(task) { return .refused(.hasSubtasks) }
    if parentOf[task] == parent { return .refused(.alreadyThere) }
    return .nest(under: parent)
}

/// Tab on a row: under the task row directly above it, in the order the rows are drawn.
public func tabNestDecision(rows: [Int64], selected: Int64, parentOf: [Int64: Int64]) -> NestDecision {
    guard let index = rows.firstIndex(of: selected), index > 0 else { return .refused(.nothingAbove) }
    return nestDecision(task: selected, onto: rows[index - 1], parentOf: parentOf)
}

// MARK: - Placing subtasks

/// A parent's "1/3": subtasks finished today, out of those plus the open ones.
public struct SubtaskCount: Equatable, Sendable {
    public var done: Int
    public var open: Int
    public init(done: Int, open: Int) {
        self.done = done
        self.open = open
    }
    public var total: Int { done + open }
    public var text: String { "\(done)/\(total)" }
    public var spoken: String { total == 1 ? "\(done) of 1 subtask done" : "\(done) of \(total) subtasks done" }
}

/// Where every subtask goes, worked out from the open tasks in the three lanes.
public struct SubtaskArrangement: Equatable, Sendable {
    public var today: [TodoTask]
    public var waiting: [TodoTask]
    public var later: [TodoTask]
    /// Open subtask to open parent, for every subtask that counts as one.
    public var parentOf: [Int64: Int64]
    /// A subtask in Today by its date while its parent isn't in Today: the parent's title, for the dimmed line above it.
    public var context: [Int64: String]
}

/// The open parent a task is a subtask of. A parent that's missing, closed, or itself a subtask leaves the task an ordinary one,
/// so nothing ever disappears (docs/TODO-PANEL.md, Subtasks).
public func subtaskParents(_ open: [TodoTask]) -> [Int64: Int64] {
    let byID = Dictionary(open.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var parents: [Int64: Int64] = [:]
    for task in open {
        guard let parentID = task.parentID, parentID != task.id, let parent = byID[parentID] else { continue }
        // Two levels in the data: the middle one is a subtask, so the bottom one shows as an ordinary task.
        if let grand = parent.parentID, grand != parent.id, byID[grand] != nil { continue }
        parents[task.id] = parentID
    }
    return parents
}

/// Subtasks go to their parent's lane, whatever their own section says. The one exception: a subtask whose day has come stays in Today
/// by its date when its parent isn't there, with the parent's title over it.
public func arrangeSubtasks(today: [TodoTask], waiting: [TodoTask], later: [TodoTask], now: Date) -> SubtaskArrangement {
    let parentOf = subtaskParents(today + waiting + later)
    guard !parentOf.isEmpty else { return SubtaskArrangement(today: today, waiting: waiting, later: later, parentOf: [:], context: [:]) }
    let todayIDs = Set(today.map(\.id))
    let waitingIDs = Set(waiting.map(\.id))
    let laterIDs = Set(later.map(\.id))
    let titles = Dictionary((today + waiting + later).map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
    var lanes: [[TodoTask]] = [[], [], []]
    var context: [Int64: String] = [:]
    for (lane, tasks) in [today, waiting, later].enumerated() {
        for task in tasks {
            guard let parent = parentOf[task.id] else {
                lanes[lane].append(task)
                continue
            }
            let parentLane = todayIDs.contains(parent) ? 0 : (waitingIDs.contains(parent) ? 1 : (laterIDs.contains(parent) ? 2 : lane))
            if lane == 0, parentLane != 0, task.dueHasArrived(now: now) {
                lanes[0].append(task)
                context[task.id] = titles[parent]
            } else {
                lanes[parentLane].append(task)
            }
        }
    }
    return SubtaskArrangement(today: lanes[0], waiting: lanes[1], later: lanes[2], parentOf: parentOf, context: context)
}

/// An ordered lane, with each parent's subtasks directly under it in the order they already had. A subtask whose parent isn't in
/// this lane keeps its own place.
public func nestedOrder(_ tasks: [TodoTask], parentOf: [Int64: Int64]) -> [TodoTask] {
    let ids = Set(tasks.map(\.id))
    var children: [Int64: [TodoTask]] = [:]
    for task in tasks { if let parent = parentOf[task.id], ids.contains(parent) { children[parent, default: []].append(task) } }
    var out: [TodoTask] = []
    for task in tasks {
        if let parent = parentOf[task.id], ids.contains(parent) { continue }
        out.append(task)
        out += children[task.id] ?? []
    }
    return out
}

/// Every parent's count: done today plus open.
public func subtaskCounts(parentOf: [Int64: Int64], doneToday: [Int64: Int]) -> [Int64: SubtaskCount] {
    var counts: [Int64: SubtaskCount] = [:]
    for parent in parentOf.values { counts[parent, default: SubtaskCount(done: doneToday[parent] ?? 0, open: 0)].open += 1 }
    return counts
}

/// The Done strip for a parent ticked with its open subtasks: "Done: Pack for the trip and 2 subtasks".
public func doneOutcome(_ title: String, subtasks: Int) -> String {
    outcomeLine("Done", doneName(title, subtasks: subtasks))
}

/// What was done, by name: the title, and how many subtasks went with it.
public func doneName(_ title: String, subtasks: Int) -> String {
    switch subtasks {
    case ..<1: return title
    case 1: return title + " and 1 subtask"
    default: return title + " and \(subtasks) subtasks"
    }
}

// MARK: - Dragging a row

/// The row under a point, from row frames in one coordinate space. The last match wins, since a later row draws over an earlier one.
public func rowUnder<Key>(_ point: CGPoint, in rows: [(key: Key, frame: CGRect)]) -> Key? {
    rows.last { $0.frame.contains(point) }?.key
}
