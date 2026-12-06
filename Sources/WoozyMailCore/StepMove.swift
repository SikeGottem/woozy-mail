// What dropping a step on another step of its project's tree means: the dependency links to add and take away, or why the drop is refused.
import Foundation

/// Columns on the flow are not stored: a step sits after the steps it waits on. So moving a step elsewhere on the flow is
/// changing what it waits on. Dropped on a step, it comes after that step alone (its other links inside the project go); dropped
/// in the first column, it waits on nothing in the project. Links to tasks outside the project are always kept.
public enum StepMove {
    public enum Refusal: String, Hashable, Sendable {
        /// The step is done, skipped, an idea, or not written yet.
        case notOpen
        /// Dropped on itself.
        case itself
        /// The target waits on the step, directly or through others: it would wait on itself.
        case loop
        /// It already comes after exactly that.
        case unchanged
        /// The target is not a step on this tree.
        case notOnTree

        /// Plain words for the hint while dragging over a refused target.
        public var words: String {
            switch self {
            case .notOpen: "Only an open step can move"
            case .itself: "Drop it on another step"
            case .loop: "This step waits on it already"
            case .unchanged: "Already there"
            case .notOnTree: "Not a step on this tree"
            }
        }
    }

    public enum Verdict: Hashable, Sendable {
        /// One change: take these links away and add these. `task` is always the moved step.
        case move(add: [StepLink], remove: [StepLink])
        case refused(Refusal)

        public var isAllowed: Bool { if case .move = self { true } else { false } }
        public var refusal: Refusal? { if case .refused(let why) = self { why } else { nil } }
    }

    /// What moving `step` after `target` means among `steps` (the project's steps, ideas included). A nil target is the first column of the
    /// flow: it waits on nothing in the project.
    public static func plan(moving id: Int, after target: Int?, steps: [ProjectStep]) -> Verdict {
        guard id > 0, let step = steps.first(where: { $0.id == id }), step.isOpen, !step.isIdea else { return .refused(.notOpen) }
        let onTree = Dictionary(steps.filter { !$0.isIdea && $0.status != .skipped }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let all = Dictionary(steps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let inside = Set(all.keys)
        let mine = step.after.filter { inside.contains($0) }
        if let target {
            if target == id { return .refused(.itself) }
            guard target > 0, onTree[target] != nil else { return .refused(.notOnTree) }
            if waits(target, on: id, steps: all) { return .refused(.loop) }
            if mine == [target] { return .refused(.unchanged) }
            let remove = unique(mine.filter { $0 != target }).map { StepLink(task: id, after: $0) }
            let add = mine.contains(target) ? [] : [StepLink(task: id, after: target)]
            return .move(add: add, remove: remove)
        }
        if mine.isEmpty { return .refused(.unchanged) }
        return .move(add: [], remove: unique(mine).map { StepLink(task: id, after: $0) })
    }

    /// The step's `after` once the move is in: the links taken away gone, the new ones added.
    public static func applied(_ after: [Int], add: [StepLink], remove: [StepLink]) -> [Int] {
        let gone = Set(remove.map(\.after))
        var next = after.filter { !gone.contains($0) }
        for link in add where !next.contains(link.after) { next.append(link.after) }
        return next
    }

    /// Whether `task` waits on `other`, directly or through steps in between.
    static func waits(_ task: Int, on other: Int, steps: [Int: ProjectStep]) -> Bool {
        var seen = Set<Int>()
        var stack = [task]
        while let next = stack.popLast() {
            for before in steps[next]?.after ?? [] {
                if before == other { return true }
                if seen.insert(before).inserted { stack.append(before) }
            }
        }
        return false
    }

    private static func unique(_ ids: [Int]) -> [Int] {
        var seen = Set<Int>()
        return ids.filter { seen.insert($0).inserted }
    }
}
