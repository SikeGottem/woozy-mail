// Today's tasks from Woozy Todo as the mail app shows them, and the few things it may ask the list to do on a click.
import Foundation

/// One open task in Woozy Todo's Today lane.
public struct TodoItem: Hashable, Identifiable, Sendable {
    public var id: Int
    public var title: String
    /// "2026-11-27", when it has a day.
    public var dueDate: String?
    /// "17:00", when it has a time.
    public var dueTime: String?
    /// How late it is by the list's own count; nil or zero when it is not.
    public var minutesLate: Int?
    public var project: String?
    public var inProgress: Bool
    /// The list's section ("today", "this_week"...), when it says. A task pinned to Today stays there whatever its date.
    public var section: String?
    /// Its own estimate, which sizes a block made for it. Nil when it has none; nothing invents one.
    public var estimatedMinutes: Int?
    /// Whole days since anything about it changed, by the list's own count. Only the pile's tasks say.
    public var untouchedDays: Int?

    public init(id: Int, title: String, dueDate: String? = nil, dueTime: String? = nil, minutesLate: Int? = nil, project: String? = nil,
                inProgress: Bool = false, section: String? = nil, estimatedMinutes: Int? = nil,
                untouchedDays: Int? = nil) {
        self.id = id; self.title = title; self.dueDate = dueDate; self.dueTime = dueTime; self.minutesLate = minutesLate
        self.project = project; self.inProgress = inProgress; self.section = section; self.estimatedMinutes = estimatedMinutes
        self.untouchedDays = untouchedDays
    }
}

/// The Today lane as Woozy Todo last worked it out.
public struct TodoDay: Hashable, Sendable {
    public var tasks: [TodoItem]
    /// When Woozy Todo wrote it. Old means its helper is not running, and the list is shown as old.
    public var asOf: Date?
    /// Tasks with no day that have sat untouched, longest first (`TaskPile`). None of them is in `tasks`.
    public var pile: [TodoItem]

    public init(tasks: [TodoItem] = [], asOf: Date? = nil, pile: [TodoItem] = []) { self.tasks = tasks; self.asOf = asOf; self.pile = pile }
}

/// Woozy Todo's list, read the way its own pill reads it and written only through its engine, so its rules, its change log and
/// its Undo hold. Nothing here runs except from a click or Return in the mail app.
public protocol TaskListSource: Sendable {
    /// Read only. Throws when the list cannot be found or read.
    func today() async throws -> TodoDay
    /// Only from a click on a task's circle. Returns the change's id, for Undo.
    func complete(id: Int) async throws -> String?
    /// Only from Return in the add field. The task goes in Today as typed.
    func add(title: String) async throws -> CreatedTask
    /// Reverses one change made here, from Undo straight after it. The list refuses if the task changed since.
    func undo(changeID: String) async throws
    /// Only from a click in the catch-up pass: a new due day (nil takes the date away, and its time with it), and the section to
    /// put it in when that changes too. A day keeps the task's time unless `clearsTime` (a time already gone by on the new day).
    /// Never completes anything. Returns the change's id, for Undo.
    func reschedule(id: Int, day: String?, section: String?, clearsTime: Bool) async throws -> String?
    /// Only from Ideas in "Clear the pile": off the plan and in with the ideas. Returns the change's id, for Undo.
    func moveToIdeas(id: Int) async throws -> String?
    /// Only from Drop in "Clear the pile": off the list for good, marked as dropped and never deleted.
    func drop(id: Int) async throws -> TaskDrop
    /// Whether this list can put a block for a task on the calendar.
    var canBlockTime: Bool { get }
    /// Only from a task dropped on the calendar: one block for it from `start` to `end`, with no guests. Returns the change's id, for Undo.
    func blockTime(id: Int, start: Date, end: Date) async throws -> String?
}

extension TaskListSource {
    public func reschedule(id: Int, day: String?, section: String?, clearsTime: Bool) async throws -> String? {
        throw MailError("This task list can't move a task's date.")
    }
    public func moveToIdeas(id: Int) async throws -> String? {
        throw MailError("This task list has no ideas to move it to.")
    }
    public func drop(id: Int) async throws -> TaskDrop {
        throw MailError("This task list can't drop a task.")
    }
    public var canBlockTime: Bool { false }
    public func blockTime(id: Int, start: Date, end: Date) async throws -> String? {
        throw MailError("Blocking time needs Woozy Todo's engine on this Mac.")
    }
}
