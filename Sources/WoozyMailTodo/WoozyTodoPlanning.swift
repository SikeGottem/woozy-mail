// Moves a task's due day (the catch-up pass and the pile), puts a task from the pile in Ideas or asks to drop it, and blocks time for a task on the calendar (a task dropped on the grid), each through Woozy Todo's engine with an argument array, on a click or a drop only.
import Foundation
import WoozyMailCore

extension WoozyTodoBridge {
    /// One `update-task`: the day, and the section when it changes too. Never a status, so nothing is ever completed here.
    public func reschedule(id: Int, day: String?, section: String?, clearsTime: Bool) async throws -> String? {
        try await call(Self.rescheduleArguments(id: id, day: day, section: section, clearsTime: clearsTime), timeout: 60)["change_id"] as? String
    }

    public func moveToIdeas(id: Int) async throws -> String? { try await setIdea(task: id, idea: true) }

    /// The engine never takes a cancel from an app on its word: it keeps it for a yes in Woozy Todo. That is an answer here, not a failure.
    public func drop(id: Int) async throws -> TaskDrop {
        let result = try await run(Self.dropArguments(id: id), timeout: 60)
        if Self.isParked(result) { return .waitsForYes }
        return .dropped(changeID: try Self.read(result)["change_id"] as? String)
    }

    public var canBlockTime: Bool { true }

    /// One `block-time` for the task, with no guests, on the engine's own block calendar. The engine re-reads the calendar and refuses
    /// a slot that has filled since; that comes back in plain words.
    public func blockTime(id: Int, start: Date, end: Date) async throws -> String? {
        let result: [String: Any]
        do {
            result = try await call(Self.blockTimeArguments(id: id, start: start, end: end), timeout: 90)
        } catch let error as MailError where error.message.contains("overlaps busy") {
            throw MailError("That time is already taken. Drop it somewhere free.")
        }
        guard let change = result["change_id"] as? String else {
            throw MailError("The block may have saved, but nothing came back to undo it with. Check the calendar.")
        }
        return change
    }

    // MARK: - Arguments

    /// A day needs its source, since the engine never invents a date: here it is the user's own click. No day clears the date and its
    /// time together.
    static func rescheduleArguments(id: Int, day: String?, section: String?, clearsTime: Bool = false) -> [String] {
        var arguments = ["update-task", String(id)]
        if let day {
            arguments += ["--due-date=\(day)", "--due-source=Picked in Woozy Mail's catch-up."]
            if clearsTime { arguments.append("--due-time=") }
        } else {
            arguments += ["--due-date=", "--due-time="]
        }
        if let section { arguments.append("--section=\(section)") }
        arguments.append("--note=Moved in Woozy Mail's catch-up.")
        return arguments
    }

    /// The click on Drop is the word the engine asks for, and the reason says so.
    static func dropArguments(id: Int) -> [String] {
        ["cancel-task", String(id), "--confirmed-by-ethan", "--reason=Dropped in Woozy Mail's Clear the pile."]
    }

    /// Times with the Sydney offset, as the engine writes them. Never `--allow-overlap`: a busy slot is refused, not doubled.
    static func blockTimeArguments(id: Int, start: Date, end: Date) -> [String] {
        ["block-time", "--start=\(iso(start))", "--end=\(iso(end))", "--task-id=\(id)", "--note=Dragged onto the calendar in Woozy Mail."]
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = LocalTime.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
