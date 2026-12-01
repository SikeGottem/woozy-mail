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

    public init(id: Int, title: String, dueDate: String? = nil, dueTime: String? = nil, minutesLate: Int? = nil, project: String? = nil,
                inProgress: Bool = false) {
        self.id = id; self.title = title; self.dueDate = dueDate; self.dueTime = dueTime; self.minutesLate = minutesLate
        self.project = project; self.inProgress = inProgress
    }
}

/// The Today lane as Woozy Todo last worked it out.
public struct TodoDay: Hashable, Sendable {
    public var tasks: [TodoItem]
    /// When Woozy Todo wrote it. Old means its helper is not running, and the list is shown as old.
    public var asOf: Date?

    public init(tasks: [TodoItem] = [], asOf: Date? = nil) { self.tasks = tasks; self.asOf = asOf }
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
}
