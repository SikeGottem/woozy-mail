// Reads Woozy Todo's Today lane from the state file its pill reads, and ticks or adds a task through its engine on a click.
import Foundation
import WoozyMailCore
import WoozyTodoCore

extension WoozyTodoBridge: TaskListSource {
    /// The file the engine rewrites after every change and every poll. WOOZY_TODO_HOME moves it, as it does for the engine.
    public static func stateFile(environment: [String: String]) -> String {
        let home: String
        if let override = TodoPlatformPaths.environmentValue("WOOZY_TODO_HOME", in: environment), !override.isEmpty {
            home = TodoPlatformPaths.expandTilde(override)
        } else {
            home = TodoPlatformPaths.joining(TodoPlatformPaths.homeDirectory(environment: environment), ".woozy-todo")
        }
        return TodoPlatformPaths.joining(home, "state.json")
    }

    var stateFile: String {
        var merged = ProcessInfo.processInfo.environment
        for (key, value) in environment { merged[key] = value }
        return Self.stateFile(environment: merged)
    }

    public func today() async throws -> TodoDay {
        try stateCache.load(path: stateFile, parse: Self.readDay)
    }

    /// The Today lane out of the engine's plan: the same rows, in the same order, the pill shows. Deadlines in the lane are
    /// left out, since only a task can be ticked here.
    static func readDay(_ data: Data) throws -> TodoDay {
        guard let plan = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw MailError("Woozy Todo's list couldn't be read.")
        }
        let lane = (plan["lanes"] as? [String: Any])?["today"] as? [[String: Any]] ?? []
        let tasks = lane.compactMap { row -> TodoItem? in
            guard (row["kind"] as? String ?? "task") == "task", let id = Self.int(row["id"]) else { return nil }
            let title = (row["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            func text(_ key: String) -> String? { (row[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            return TodoItem(id: id, title: title, dueDate: text("due_date"), dueTime: text("due_time"),
                            minutesLate: Self.int(row["minutes_late"]), project: text("project"),
                            inProgress: row["status"] as? String == "in_progress", section: text("section"),
                            estimatedMinutes: Self.int(row["estimated_minutes"]).flatMap { $0 > 0 ? $0 : nil })
        }
        return TodoDay(tasks: tasks, asOf: (plan["generated_at"] as? String).flatMap(time))
    }

    /// The engine's time stamps: ISO 8601 with an offset, with or without fractions of a second.
    static func time(_ text: String) -> Date? {
        if text.contains(".") {
            return Formatters.iso8601(fractional: true).date(from: text)
                ?? Formatters.iso8601(fractional: false).date(from: text)
        }
        return Formatters.iso8601(fractional: false).date(from: text)
            ?? Formatters.iso8601(fractional: true).date(from: text)
    }

    public func complete(id: Int) async throws -> String? {
        let changeID = try await call(Self.tickArguments(id: id), timeout: 60)["change_id"] as? String
        stateCache.invalidate()
        return changeID
    }

    public func add(title: String) async throws -> CreatedTask {
        let result = try await call(Self.quickAddArguments(title: title), timeout: 60)
        guard let row = result["task"] as? [String: Any], let id = Self.int(row["id"]) else {
            throw MailError("Woozy Todo saved nothing it could report back. Check its list before trying again.")
        }
        stateCache.invalidate()
        return CreatedTask(id: id, title: row["title"] as? String ?? title, changeID: result["change_id"] as? String)
    }

    public func undo(changeID: String) async throws {
        try await undoChange(id: changeID)
        stateCache.invalidate()
    }

    /// The note is the confirmation the engine asks for: who said it was done, and how.
    static func tickArguments(id: Int) -> [String] {
        ["complete-task", String(id), "--confirmed-by-ethan", "--note=Ticked in Woozy Mail's task list."]
    }

    /// The title goes after `--`, so text starting with a dash can never become a flag.
    static func quickAddArguments(title: String) -> [String] {
        ["add-task", "--section=today", "--note=Typed in Woozy Mail's task list.", "--", oneLine(title, limit: 200)]
    }
}
