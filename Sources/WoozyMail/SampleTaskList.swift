// A made-up Today list for --demo and the picture modes, so tasks can be shown without touching Woozy Todo.
import Foundation
import WoozyMailCore

/// Four believable tasks around `now`. Ticks and adds live in memory only.
final class SampleTaskList: TaskListSource, @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [TodoItem]
    private var removed: [String: (TodoItem, Int)] = [:]
    private var counter = 900
    private let now: Date
    /// Makes every read fail with this reason, for the picture of a list that cannot be read.
    var failure: String?
    /// Minutes since the list was written, for the picture of an old list.
    var age: TimeInterval = 60

    init(now: Date) {
        self.now = now
        let today = Sydney.dayString(now)
        tasks = [
            TodoItem(id: 901, title: "Send Nadia the December drafts", dueDate: today, dueTime: "17:00", project: "Juniper"),
            TodoItem(id: 902, title: "Fernhill signage proof", project: "Fernhill", inProgress: true),
            TodoItem(id: 903, title: "Economics quiz prep", dueDate: today),
            TodoItem(id: 904, title: "Pick a shop icon for Kofi"),
        ]
    }

    func today() async throws -> TodoDay {
        try lock.withLock {
            if let failure { throw MailError(failure) }
            return TodoDay(tasks: tasks, asOf: now.addingTimeInterval(-age))
        }
    }

    func complete(id: Int) async throws -> String? {
        lock.withLock {
            guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
            let change = "sample-\(id)"
            removed[change] = (tasks.remove(at: index), index)
            return change
        }
    }

    func add(title: String) async throws -> CreatedTask {
        lock.withLock {
            counter += 1
            tasks.append(TodoItem(id: counter, title: title))
            return CreatedTask(id: counter, title: title, changeID: "sample-add-\(counter)")
        }
    }

    func undo(changeID: String) async throws {
        lock.withLock {
            guard let (task, index) = removed.removeValue(forKey: changeID) else { return }
            tasks.insert(task, at: min(index, tasks.count))
        }
    }
}
