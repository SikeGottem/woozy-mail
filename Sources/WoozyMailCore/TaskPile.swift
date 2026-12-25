// The pile: open tasks with no day that nobody has touched for a week, which "Clear the pile" goes through one at a time. Pure rules, shared by every task list.
import Foundation

public enum TaskPile {
    /// Left alone this many days, a task with no day joins the pile.
    public static let untouchedDays = 7

    /// Whether a task belongs in the pile: not started, no day, not pinned to Today, not already an idea, and left alone long enough.
    /// How long is the list's own count; a task whose list can't say how long is never called untouched.
    public static func holds(_ task: TodoItem) -> Bool {
        guard !task.inProgress, (task.dueDate ?? "").isEmpty, let days = task.untouchedDays else { return false }
        return days >= untouchedDays && task.section != "today" && task.section != "someday"
    }

    /// The pile out of a list's open tasks: longest untouched first, then the list's own order.
    public static func pile(_ tasks: [TodoItem]) -> [TodoItem] {
        tasks.enumerated()
            .filter { holds($0.element) }
            .sorted { a, b in
                let (x, y) = (a.element.untouchedDays ?? 0, b.element.untouchedDays ?? 0)
                return x == y ? a.offset < b.offset : x > y
            }
            .map(\.element)
    }
}

/// What became of a task dropped from the pile.
public enum TaskDrop: Hashable, Sendable {
    /// It is off the list, kept and not deleted. The change's id is for Undo.
    case dropped(changeID: String?)
    /// Woozy Todo asks for a yes of its own before it drops a task. Nothing has changed until then.
    case waitsForYes
}
