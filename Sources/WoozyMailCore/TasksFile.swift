// The tasks.json format behind LocalProjects: reads a hand-edited file leniently (defaults, unknown keys kept) and strictly where a guess would change data, and writes it back pretty-printed with sorted keys.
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
struct TasksWorld: Hashable, Sendable {
    struct Project: Hashable, Sendable {
        var id: Int
        var name: String
        var icon: String?
        var color: String?
        var status: ProjectStatus = .active
        var extra: [String: JSONValue] = [:]
    }

    struct Item: Hashable, Sendable {
        var id: Int
        var title: String
        var status: StepStatus = .todo
        var priority = "medium"
        var dueDate: String?
        var dueTime: String?
        var sortOrder = 0
        var isIdea = false
        var projectID: Int?
        /// The ids this task waits on, sorted, each once.
        var after: [Int] = []
        var extra: [String: JSONValue] = [:]
    }

    var projects: [Int: Project] = [:]
    var items: [Int: Item] = [:]
    var extra: [String: JSONValue] = [:]
}

/// Reading and writing the file. Version 1 is the only one so far.
enum TasksFile {
    static let version = 1

    // MARK: Reading

    /// Throws a plain sentence naming what is wrong, so whoever edited the file can fix it.
    static func decode(_ data: Data) throws -> TasksWorld {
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

        // Projects without an id get the next free one, in file order, so the same file always reads the same way.
        var nextProject = (projectRows.compactMap(\.0).max() ?? 0) + 1
        var projectIDs: [Int] = []
        for (id, var project, steps) in projectRows {
            if id == nil { project.id = nextProject; nextProject += 1 }
            guard world.projects[project.id] == nil else { throw MailError("Two projects share the id \(project.id).") }
            world.projects[project.id] = project
            projectIDs.append(project.id)
            for (index, value) in steps.enumerated() {
                pending.append(try item(value, label: "Step \(index + 1) of \(project.name)", projectID: project.id))
            }
        }
        for (index, value) in try array(top.removeValue(forKey: "tasks"), "\"tasks\"").enumerated() {
            pending.append(try item(value, label: "Task \(index + 1) in \"tasks\"", projectID: nil))
        }

        var nextItem = (pending.compactMap(\.0).max() ?? 0) + 1
        for (id, var item, _) in pending {
            if let id { item.id = id } else { item.id = nextItem; nextItem += 1 }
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
        let text = String(describing: (error as NSError).userInfo[NSDebugDescriptionErrorKey] ?? "")
            + String(describing: (error as? DecodingError).map { "\($0)" } ?? "")
        if let range = text.range(of: #"line (\d+)"#, options: .regularExpression) { return " (\(text[range]))" }
        return ""
    }

    // MARK: Writing

    /// Projects by id with their steps in tree order, then the loose tasks. Pretty-printed, keys sorted, ending in a newline.
    static func encode(_ world: TasksWorld) throws -> Data {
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
