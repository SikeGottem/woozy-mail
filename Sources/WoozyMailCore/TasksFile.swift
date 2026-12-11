// The tasks.json format: read once to move an old file into the task database (leniently for defaults and unknown keys, strictly where a guess would change data), and written pretty-printed with sorted keys for the read-only export.
import Foundation

/// Any JSON value, so keys the app doesn't know survive the next save untouched.
public enum JSONValue: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() { self = .null }
        else if let value = try? box.decode(Bool.self) { self = .bool(value) }
        else if let value = try? box.decode(Int.self) { self = .int(value) }
        else if let value = try? box.decode(Double.self) { self = .double(value) }
        else if let value = try? box.decode(String.self) { self = .string(value) }
        else if let value = try? box.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try box.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .null: try box.encodeNil()
        case .bool(let value): try box.encode(value)
        case .int(let value): try box.encode(value)
        case .double(let value): try box.encode(value)
        case .string(let value): try box.encode(value)
        case .array(let value): try box.encode(value)
        case .object(let value): try box.encode(value)
        }
    }
}

/// Everything tasks.json holds, flat: projects by id, and every task (steps and loose ones) by id with the project it is in.
public struct TasksWorld: Hashable, Sendable {
    public struct Project: Hashable, Sendable {
        public var id: Int
        public var name: String
        public var icon: String?
        public var color: String?
        public var status: ProjectStatus = .active
        public var extra: [String: JSONValue] = [:]
        public init(id: Int, name: String, icon: String? = nil, color: String? = nil, status: ProjectStatus = .active, extra: [String: JSONValue] = [:]) {
            self.id = id; self.name = name; self.icon = icon; self.color = color; self.status = status; self.extra = extra
        }
    }

    public struct Item: Hashable, Sendable {
        public var id: Int
        public var title: String
        public var status: StepStatus = .todo
        public var priority = "medium"
        public var dueDate: String?
        public var dueTime: String?
        public var sortOrder = 0
        public var isIdea = false
        public var projectID: Int?
        /// The ids this task waits on, sorted, each once.
        public var after: [Int] = []
        public var extra: [String: JSONValue] = [:]
        public init(id: Int, title: String, status: StepStatus = .todo, priority: String = "medium", dueDate: String? = nil, dueTime: String? = nil,
                    sortOrder: Int = 0, isIdea: Bool = false, projectID: Int? = nil, after: [Int] = [], extra: [String: JSONValue] = [:]) {
            self.id = id; self.title = title; self.status = status; self.priority = priority; self.dueDate = dueDate; self.dueTime = dueTime
            self.sortOrder = sortOrder; self.isIdea = isIdea; self.projectID = projectID; self.after = after; self.extra = extra
        }
    }

    public var projects: [Int: Project] = [:]
    public var items: [Int: Item] = [:]
    public var extra: [String: JSONValue] = [:]
    public init() {}
}

/// Reading and writing the file. Version 1 is the only one so far.
public enum TasksFile {
    public static let fileName = "tasks.json"
    public static let version = 1

    // MARK: Reading

    /// Throws a plain sentence naming what is wrong, so whoever edited the file can fix it.
    public static func decode(_ data: Data) throws -> TasksWorld {
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return TasksWorld() }
        let root: JSONValue
        do { root = try JSONDecoder().decode(JSONValue.self, from: data) } catch {
            throw MailError("It isn't valid JSON\(position(error)).")
        }
        guard case .object(var top) = root else { throw MailError("The top level must be an object with \"projects\" and \"tasks\".") }
        if let version = top.removeValue(forKey: "version") {
            guard case .int(let number) = version else { throw MailError("\"version\" must be a whole number.") }
            guard number <= Self.version else { throw MailError("It was written by a newer Woozy Mail (version \(number)).") }
        }
        var world = TasksWorld()
        var pending: [(Int?, TasksWorld.Item, String)] = []
        var projectRows: [(Int?, TasksWorld.Project, [JSONValue])] = []

        for (index, value) in try array(top.removeValue(forKey: "projects"), "\"projects\"").enumerated() {
            guard case .object(var row) = value else { throw MailError("Project \(index + 1) in \"projects\" isn't an object.") }
            let label = "Project \(index + 1)"
            let id = try int(row.removeValue(forKey: "id"), "\(label)'s \"id\"")
            let name = try string(row.removeValue(forKey: "name"), "\(label)'s \"name\"")?.trimmingCharacters(in: .whitespacesAndNewlines)
            var project = TasksWorld.Project(id: id ?? 0, name: (name?.isEmpty ?? true) ? "Untitled project" : name!)
            project.icon = try string(row.removeValue(forKey: "icon"), "\(label)'s \"icon\"")
            project.color = try string(row.removeValue(forKey: "color"), "\(label)'s \"color\"")
            if let raw = try string(row.removeValue(forKey: "status"), "\(label)'s \"status\"") {
                guard let status = ProjectStatus(rawValue: raw) else {
                    throw MailError("\(project.name) has the status \"\(raw)\"; use active, on_hold, done or archived.")
                }
                project.status = status
            }
            let steps = try array(row.removeValue(forKey: "steps"), "\(project.name)'s \"steps\"")
            project.extra = row
            projectRows.append((id, project, steps))
        }

        // An id is never made up on reading: one given now and not saved could point at another task by the next read.
        for (id, project, steps) in projectRows {
            guard id != nil else { throw MailError("The project \(project.name) has no id. Give it the highest project id in the file + 1.") }
            guard world.projects[project.id] == nil else { throw MailError("Two projects share the id \(project.id).") }
            world.projects[project.id] = project
            for (index, value) in steps.enumerated() {
                pending.append(try item(value, label: "Step \(index + 1) of \(project.name)", projectID: project.id))
            }
        }
        for (index, value) in try array(top.removeValue(forKey: "tasks"), "\"tasks\"").enumerated() {
            pending.append(try item(value, label: "Task \(index + 1) in \"tasks\"", projectID: nil))
        }

        for (id, item, _) in pending {
            guard id != nil else { throw MailError("The task \(item.title) has no id. Give it the highest task id in the file + 1.") }
            guard world.items[item.id] == nil else { throw MailError("Two tasks share the id \(item.id).") }
            world.items[item.id] = item
        }
        world.extra = top
        return world
    }

    private static func item(_ value: JSONValue, label: String, projectID: Int?) throws -> (Int?, TasksWorld.Item, String) {
        guard case .object(var row) = value else { throw MailError("\(label) isn't an object.") }
        let id = try int(row.removeValue(forKey: "id"), "\(label)'s \"id\"")
        let title = try string(row.removeValue(forKey: "title"), "\(label)'s \"title\"")?.trimmingCharacters(in: .whitespacesAndNewlines)
        var item = TasksWorld.Item(id: id ?? 0, title: (title?.isEmpty ?? true) ? "Untitled" : title!, projectID: projectID)
        let name = id.map { "Task \($0)" } ?? label
        if let raw = try string(row.removeValue(forKey: "status"), "\(name)'s \"status\"") {
            guard let status = StepStatus(rawValue: raw) else {
                throw MailError("\(name) has the status \"\(raw)\"; use todo, in_progress, done or skipped.")
            }
            item.status = status
        }
        item.priority = try string(row.removeValue(forKey: "priority"), "\(name)'s \"priority\"") ?? "medium"
        item.dueDate = try string(row.removeValue(forKey: "due_date"), "\(name)'s \"due_date\"")
        item.dueTime = try string(row.removeValue(forKey: "due_time"), "\(name)'s \"due_time\"")
        item.sortOrder = try int(row.removeValue(forKey: "sort_order"), "\(name)'s \"sort_order\"") ?? 0
        if let idea = row.removeValue(forKey: "idea"), idea != .null {
            guard case .bool(let on) = idea else { throw MailError("\(name)'s \"idea\" must be true or false.") }
            item.isIdea = on
        }
        let after = try array(row.removeValue(forKey: "after"), "\(name)'s \"after\"").map { value -> Int in
            guard case .int(let other) = value else { throw MailError("\(name)'s \"after\" must list task ids (whole numbers).") }
            return other
        }
        item.after = Array(Set(after)).sorted()
        item.extra = row
        return (id, item, label)
    }

    private static func array(_ value: JSONValue?, _ what: String) throws -> [JSONValue] {
        switch value {
        case nil, .null?: return []
        case .array(let list)?: return list
        default: throw MailError("\(what) must be a list.")
        }
    }

    private static func int(_ value: JSONValue?, _ what: String) throws -> Int? {
        switch value {
        case nil, .null?: return nil
        case .int(let number)?: return number
        default: throw MailError("\(what) must be a whole number.")
        }
    }

    private static func string(_ value: JSONValue?, _ what: String) throws -> String? {
        switch value {
        case nil, .null?: return nil
        case .string(let text)?: return text
        default: throw MailError("\(what) must be text in quotes.")
        }
    }

    /// " (line 4)" when the parser says where it stopped.
    private static func position(_ error: Error) -> String {
        #if canImport(Darwin)
        let debugKey = NSDebugDescriptionErrorKey
        #else
        let debugKey = "NSDebugDescription"
        #endif
        let text = String(describing: (error as NSError).userInfo[debugKey] ?? "")
            + String(describing: (error as? DecodingError).map { "\($0)" } ?? "")
        if let range = text.range(of: #"line (\d+)"#, options: .regularExpression) { return " (\(text[range]))" }
        return ""
    }

    // MARK: Writing

    /// Projects by id with their steps in tree order, then the loose tasks. Pretty-printed, keys sorted, ending in a newline.
    public static func encode(_ world: TasksWorld) throws -> Data {
        let byOrder: (TasksWorld.Item, TasksWorld.Item) -> Bool = { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
        let projects = world.projects.values.sorted { $0.id < $1.id }.map { project -> JSONValue in
            var row = project.extra
            row["id"] = .int(project.id)
            row["name"] = .string(project.name)
            row["status"] = .string(project.status.rawValue)
            row["icon"] = project.icon.map(JSONValue.string)
            row["color"] = project.color.map(JSONValue.string)
            row["steps"] = .array(world.items.values.filter { $0.projectID == project.id }.sorted(by: byOrder).map(row(for:)))
            return .object(row)
        }
        var root = world.extra
        root["version"] = .int(version)
        root["projects"] = .array(projects)
        root["tasks"] = .array(world.items.values.filter { $0.projectID == nil }.sorted(by: byOrder).map(row(for:)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JSONValue.object(root)) + Data("\n".utf8)
    }

    private static func row(for item: TasksWorld.Item) -> JSONValue {
        var row = item.extra
        row["id"] = .int(item.id)
        row["title"] = .string(item.title)
        row["status"] = .string(item.status.rawValue)
        row["after"] = .array(item.after.map(JSONValue.int))
        row["idea"] = .bool(item.isIdea)
        row["sort_order"] = .int(item.sortOrder)
        if item.priority != "medium" { row["priority"] = .string(item.priority) } else { row["priority"] = nil }
        row["due_date"] = item.dueDate.map(JSONValue.string)
        row["due_time"] = item.dueTime.map(JSONValue.string)
        return .object(row)
    }
}
