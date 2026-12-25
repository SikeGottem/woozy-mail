// A made-up Today list for --demo and the picture modes, so tasks can be shown without touching Woozy Todo.
import Foundation
import WoozyMailCalendar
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
    /// Where a task dropped on the calendar shows as a block, in the demo and the pictures.
    private let calendar: SampleCalendarSource?
    private var undoMoves: [String: (TodoItem, Int)] = [:]
    private var pile: [TodoItem] = []
    private var undoPile: [String: [TodoItem]] = [:]
    /// Answers a drop the way Woozy Todo's engine does: kept for a yes there, and nothing changed.
    var asksBeforeDropping = false
    private var blocks: [String: String] = [:]

    /// `earlier` adds three tasks from days gone by, for the catch-up pictures; `pile` adds four with no day that nobody has touched.
    init(now: Date, calendar: SampleCalendarSource? = nil, earlier: Bool = false, pile hasPile: Bool = false) {
        self.now = now
        self.calendar = calendar
        let today = LocalTime.dayString(now)
        func ago(_ days: Int) -> String { LocalTime.dayString(LocalTime.calendar.date(byAdding: .day, value: -days, to: now) ?? now) }
        tasks = earlier ? [
            TodoItem(id: 905, title: "Reply to Fernhill about the invoice", dueDate: ago(2), project: "Fernhill"),
            TodoItem(id: 906, title: "Book the dentist", dueDate: ago(9)),
            TodoItem(id: 907, title: "Read week 11 tutorial notes", dueDate: ago(1), dueTime: "09:00", section: "today"),
        ] : []
        tasks += [
            TodoItem(id: 901, title: "Send Nadia the December drafts", dueDate: today, dueTime: "17:00", project: "Juniper"),
            TodoItem(id: 902, title: "Fernhill signage proof", project: "Fernhill", inProgress: true),
            TodoItem(id: 903, title: "Economics quiz prep", dueDate: today),
            TodoItem(id: 904, title: "Pick a shop icon for Kofi", estimatedMinutes: 45),
        ]
        if hasPile {
            pile = [
                TodoItem(id: 911, title: "Renew the library card", section: "this_week", untouchedDays: 23),
                TodoItem(id: 912, title: "Write the brand guide", project: "Fernhill", section: "this_week", untouchedDays: 18),
                TodoItem(id: 913, title: "Look up a cheaper print shop for the zine", project: "Tidepool zine", section: "this_week", untouchedDays: 12),
                TodoItem(id: 914, title: "Back up the old laptop", section: "this_week", untouchedDays: 9),
            ]
        }
    }

    func today() async throws -> TodoDay {
        try lock.withLock {
            if let failure { throw MailError(failure) }
            return TodoDay(tasks: tasks, asOf: now.addingTimeInterval(-age), pile: pile)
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
        let block = lock.withLock { () -> String? in
            if let (task, index) = removed.removeValue(forKey: changeID) { tasks.insert(task, at: min(index, tasks.count)) }
            if let (before, index) = undoMoves.removeValue(forKey: changeID) {
                tasks.removeAll { $0.id == before.id }
                tasks.insert(before, at: min(index, tasks.count))
            }
            if let before = undoPile.removeValue(forKey: changeID) {
                let back = Set(before.map(\.id))
                tasks.removeAll { back.contains($0.id) }
                pile = before
            }
            return blocks.removeValue(forKey: changeID)
        }
        if let block { calendar?.remove(eventID: block) }
    }

    func reschedule(id: Int, day: String?, section: String?, clearsTime: Bool) async throws -> String? {
        lock.withLock {
            if let (change, item) = takeFromPile(id) {
                if let day, day <= LocalTime.dayString(now) {
                    tasks.append(TodoItem(id: item.id, title: item.title, dueDate: day, project: item.project, section: item.section))
                }
                return change
            }
            guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
            counter += 1
            let change = "sample-move-\(counter)"
            undoMoves[change] = (tasks[index], index)
            var task = tasks[index]
            task.dueDate = day
            if day == nil || clearsTime { task.dueTime = nil }
            if let section { task.section = section }
            // In Today while pinned there or due by today, as the real list has it; otherwise off it.
            if task.section == "today" || (day.map { $0 <= LocalTime.dayString(now) } ?? false) {
                tasks[index] = task
            } else {
                tasks.remove(at: index)
            }
            return change
        }
    }

    /// Called with the lock held.
    private func takeFromPile(_ id: Int) -> (change: String, item: TodoItem)? {
        guard let index = pile.firstIndex(where: { $0.id == id }) else { return nil }
        counter += 1
        let change = "sample-pile-\(counter)"
        undoPile[change] = pile
        return (change, pile.remove(at: index))
    }

    func moveToIdeas(id: Int) async throws -> String? { lock.withLock { takeFromPile(id)?.change } }

    func drop(id: Int) async throws -> TaskDrop {
        lock.withLock { asksBeforeDropping ? .waitsForYes : .dropped(changeID: takeFromPile(id)?.change) }
    }

    var canBlockTime: Bool { true }

    func blockTime(id: Int, start: Date, end: Date) async throws -> String? {
        let (change, title) = lock.withLock { () -> (String, String) in
            counter += 1
            let title = tasks.first { $0.id == id }?.title ?? "Block"
            blocks["sample-block-\(counter)"] = "block-\(counter)"
            return ("sample-block-\(counter)", title)
        }
        let info = SampleCalendarSource.personal
        let eventID = "block-" + (change.split(separator: "-").last.map(String.init) ?? "0")
        calendar?.add(CalendarEvent(id: "\(info.id)/\(eventID)", eventID: eventID, calendarID: info.id, accountEmail: SampleCalendarSource.account,
                                    title: title, start: start, end: end, isAllDay: false, location: nil, notes: nil, webURL: nil, isRecurring: false,
                                    originalStart: nil, isFree: false, guestCount: 0, myResponse: nil, meetingURL: nil))
        return change
    }
}
