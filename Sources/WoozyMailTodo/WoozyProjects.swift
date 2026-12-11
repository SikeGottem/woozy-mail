// Maps the Tasks screen's project reads and writes onto Woozy Todo's engine commands (woozyctl), parsing its JSON defensively.
import Foundation
import WoozyMailCore

extension WoozyTodoBridge: ProjectSource {
    public func projects(includeArchived: Bool) async throws -> [ProjectSummary] {
        let result = try await readLimiter.withPermit {
            try await call(Self.listProjectsArguments(includeArchived: includeArchived), timeout: 30)
        }
        return (result["projects"] as? [[String: Any]] ?? []).compactMap(Self.summary)
    }

    public func project(id: Int) async throws -> ProjectDetail {
        let result = try await readLimiter.withPermit {
            try await call(["get-project", "--id=\(id)"], timeout: 30)
        }
        guard let row = result["project"] as? [String: Any], let project = Self.summary(row) else {
            throw MailError("Woozy Todo didn't send that project back. Refresh and try again.")
        }
        let external = (result["external"] as? [[String: Any]] ?? []).compactMap { row -> ExternalStep? in
            guard let id = Self.int(row["id"]), let state = Self.status(row["status"]) else { return nil }
            return ExternalStep(id: id, title: Self.text(row["title"]) ?? "Untitled", status: state,
                                projectName: Self.text(row["project_name"]))
        }
        return ProjectDetail(project: project, steps: Self.steps(result["steps"]), external: external)
    }

    public func looseTasks() async throws -> [ProjectStep] {
        let result = try await readLimiter.withPermit {
            try await call(["list-loose"], timeout: 30)
        }
        return Self.steps(result["steps"])
    }

    public func createProject(name: String, icon: String?, color: String?, fromTask: Int?) async throws -> ProjectSummary {
        let result = try await call(Self.createProjectArguments(name: name, icon: icon, color: color, fromTask: fromTask), timeout: 60)
        guard let row = result["project"] as? [String: Any], let project = Self.summary(row) else {
            throw MailError("Woozy Todo saved nothing it could report back. Check its list before trying again.")
        }
        return project
    }

    public func updateProject(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) async throws -> String? {
        try await call(Self.updateProjectArguments(id: id, name: name, icon: icon, color: color, status: status), timeout: 60)["change_id"] as? String
    }

    public func dissolveProject(id: Int) async throws -> String? {
        try await call(["dissolve-project", "--id=\(id)"], timeout: 60)["change_id"] as? String
    }

    public func addStep(projectID: Int?, title: String, after: [Int], idea: Bool) async throws -> CreatedTask {
        let result = try await call(Self.addStepArguments(projectID: projectID, title: title, after: after, idea: idea), timeout: 60)
        guard let row = result["task"] as? [String: Any], let id = Self.int(row["id"]) else {
            throw MailError("Woozy Todo saved nothing it could report back. Check its list before trying again.")
        }
        return CreatedTask(id: id, title: Self.text(row["title"]) ?? title, changeID: result["change_id"] as? String)
    }

    public func moveTask(id: Int, toProject projectID: Int?) async throws -> String? {
        let target = projectID.map { "--project-id=\($0)" } ?? "--no-project"
        return try await call(["move-task", "--id=\(id)", target], timeout: 60)["change_id"] as? String
    }

    public func addDependency(task: Int, after: Int) async throws -> String? {
        try await call(["add-dependency", "--task=\(task)", "--after=\(after)"], timeout: 60)["change_id"] as? String
    }

    public func removeDependency(task: Int, after: Int) async throws -> String? {
        try await call(["remove-dependency", "--task=\(task)", "--after=\(after)"], timeout: 60)["change_id"] as? String
    }

    public func setStatus(task: Int, status: StepStatus) async throws -> String? {
        switch status {
        case .done:
            return try await call(Self.stepDoneArguments(id: task), timeout: 60)["change_id"] as? String
        case .todo, .inProgress:
            return try await call(["update-task", String(task), "--status=\(status.rawValue)"], timeout: 60)["change_id"] as? String
        case .skipped:
            throw MailError("Skipping a step isn't something Woozy Mail does.")
        }
    }

    public func setIdea(task: Int, idea: Bool) async throws -> String? {
        try await call(["set-idea", "--id=\(task)", idea ? "--on" : "--off"], timeout: 60)["change_id"] as? String
    }

    public func rename(task: Int, title: String) async throws -> String? {
        try await call(["update-task", String(task), "--title=\(Self.oneLine(title, limit: 200))"], timeout: 60)["change_id"] as? String
    }

    public func setDue(task: Int, day: String?) async throws -> String? {
        try await call(Self.setDueArguments(id: task, day: day), timeout: 60)["change_id"] as? String
    }

    public func reorder(ids: [Int]) async throws -> String? {
        try await call(["reorder", "--ids=\(ids.map(String.init).joined(separator: ","))"], timeout: 60)["change_id"] as? String
    }

    public func applyPlan(add: [StepLink], remove: [StepLink], order: [Int]) async throws -> String? {
        try await call(["apply-plan", "--json-input", "-"], stdin: Self.planJSON(add: add, remove: remove, order: order), timeout: 90)["change_id"] as? String
    }

    // MARK: - Arguments

    static func listProjectsArguments(includeArchived: Bool) -> [String] {
        includeArchived ? ["list-projects", "--include-archived"] : ["list-projects"]
    }

    static func createProjectArguments(name: String, icon: String?, color: String?, fromTask: Int?) -> [String] {
        var arguments = ["create-project"]
        let clean = oneLine(name, limit: 120)
        if !clean.isEmpty { arguments.append("--name=\(clean)") }
        if let icon, !icon.isEmpty { arguments.append("--icon=\(icon)") }
        if let color, !color.isEmpty { arguments.append("--color=\(color)") }
        if let fromTask { arguments.append("--from-task=\(fromTask)") }
        return arguments
    }

    static func updateProjectArguments(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) -> [String] {
        var arguments = ["update-project", "--id=\(id)"]
        if let name { arguments.append("--name=\(oneLine(name, limit: 120))") }
        if let icon { arguments.append("--icon=\(icon)") }
        if let color { arguments.append("--color=\(color)") }
        if let status { arguments.append("--status=\(status.rawValue)") }
        return arguments
    }

    /// `--after` takes the ids as separate words and comes before the other flags; the title goes after `--` so a leading dash stays text.
    static func addStepArguments(projectID: Int?, title: String, after: [Int], idea: Bool) -> [String] {
        var arguments = ["add-step"]
        if let projectID { arguments.append("--project-id=\(projectID)") }
        if idea { arguments.append("--idea") }
        // The engine takes the title as an option, so it goes as one `--title=` word (a title starting with dashes still parses),
        // and each id it waits on as its own `--after=`.
        arguments += after.map { "--after=\($0)" }
        arguments.append("--title=\(oneLine(title, limit: 200))")
        return arguments
    }

    /// A click on Done is the confirmation the engine asks for, as it is for the Today list.
    static func stepDoneArguments(id: Int) -> [String] {
        ["complete-task", String(id), "--confirmed-by-ethan", "--note=Marked done in Woozy Mail's Tasks screen."]
    }

    /// A day needs its source (the engine never invents a date). Clearing passes empty values, which the engine reads as none; the
    /// time goes with the day. A repeating task's refusal comes back as the engine's own words.
    static func setDueArguments(id: Int, day: String?) -> [String] {
        guard let day else { return ["update-task", String(id), "--due-date=", "--due-time="] }
        return ["update-task", String(id), "--due-date=\(day)", "--due-source=Set in Woozy Mail's Tasks screen."]
    }

    static func planJSON(add: [StepLink], remove: [StepLink], order: [Int]) -> String {
        let object: [String: Any] = ["add": add.map { [$0.task, $0.after] }, "remove": remove.map { [$0.task, $0.after] }, "order": order]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Parsing

    static func int(_ value: Any?) -> Int? {
        guard let value else { return nil }
        #if canImport(CoreFoundation) && !os(Windows)
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue }
        #else
        if type(of: value) == Bool.self { return nil }
        if type(of: value) == Int.self, let int = value as? Int { return int }
        if type(of: value) == Int64.self, let int64 = value as? Int64 { return Int(int64) }
        if type(of: value) == Double.self, let double = value as? Double, double.isFinite { return Int(double) }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode != "B" && typeCode != "c" { return number.intValue }
            return nil
        }
        #endif
        return (value as? String).flatMap { Int($0) }
    }

    static func bool(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let int = value as? Int { return int != 0 }
        if let int64 = value as? Int64 { return int64 != 0 }
        if let double = value as? Double { return double != 0 }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }

    static func text(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    /// A missing status reads as todo. Cancelled reads as skipped, so a cancelled task that slips through holds nothing up and is
    /// never drawn as open. Any other word the app does not know drops the row rather than guessing it is open.
    static func status(_ value: Any?) -> StepStatus? {
        guard let word = value as? String else { return .todo }
        if word == "cancelled" { return .skipped }
        return StepStatus(rawValue: word)
    }

    static func summary(_ row: [String: Any]) -> ProjectSummary? {
        guard let id = int(row["id"]), let name = text(row["name"]) else { return nil }
        return ProjectSummary(id: id, name: name, icon: text(row["icon"]), color: text(row["color"]),
                              status: (row["status"] as? String).flatMap(ProjectStatus.init(rawValue:)) ?? .active,
                              openCount: int(row["open_count"]) ?? 0, doneCount: int(row["done_count"]) ?? 0,
                              nowTitle: text(row["now_title"]), canStartCount: int(row["can_start_count"]) ?? 0)
    }

    static func steps(_ value: Any?) -> [ProjectStep] {
        (value as? [[String: Any]] ?? []).compactMap { row in
            guard let id = int(row["id"]), let title = text(row["title"]), let state = Self.status(row["status"]) else { return nil }
            return ProjectStep(id: id, title: title, status: state, priority: text(row["priority"]) ?? "medium",
                               dueDate: text(row["due_date"]), dueTime: text(row["due_time"]), sortOrder: int(row["sort_order"]) ?? 0,
                               after: (row["after"] as? [Any] ?? []).compactMap { int($0) },
                               isIdea: bool(row["is_idea"]), projectID: int(row["project_id"]))
        }
    }
}
