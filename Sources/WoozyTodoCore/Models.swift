// Plain value types the panel renders: tasks, triage suggestions, GitHub issues, and the per-refresh snapshot.
import Foundation

/// Suggested picks top Today up to this many open tasks. It is about suggestions only, not a limit on Today.
public let pickTarget = 3
public let suggestionDisplayLimit = 5
public let dueWindowDays = 14

public struct TodoTask: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let title: String
    public let section: String?
    public let status: String
    public let priority: String
    public let dueDate: String?
    /// "HH:MM" on a 24-hour clock, when the task has a specific time.
    public let dueTime: String?
    public let estimatedMinutes: Int?
    public let blockedReason: String?
    public let projectName: String?
    public let context: String?
    public let taskDescription: String?
    /// Sender and https link of the triage suggestion this task was promoted from, when there is one.
    public let originSender: String?
    public let originURL: URL?
    /// The stored repeat rule, when it repeats.
    public let recurring: String?
    /// When it last went to in progress, from task_logs.
    public let startedAt: Date?
    /// tasks.parent_id: the task this is a subtask of. Only counts while that task is open and top-level (docs/TODO-PANEL.md, Subtasks).
    public let parentID: Int64?

    public init(id: Int64, title: String, section: String?, status: String, priority: String = "medium",
                dueDate: String? = nil, dueTime: String? = nil, estimatedMinutes: Int? = nil, blockedReason: String? = nil,
                projectName: String? = nil, context: String? = nil, taskDescription: String? = nil,
                originSender: String? = nil, originURL: URL? = nil, recurring: String? = nil, startedAt: Date? = nil, parentID: Int64? = nil) {
        self.id = id
        self.title = title
        self.section = section
        self.status = status
        self.priority = priority
        self.dueDate = dueDate
        self.dueTime = dueTime
        self.estimatedMinutes = estimatedMinutes
        self.blockedReason = blockedReason
        self.projectName = projectName
        self.context = context
        self.taskDescription = taskDescription
        self.originSender = originSender
        self.originURL = originURL
        self.recurring = recurring
        self.startedAt = startedAt
        self.parentID = parentID
    }

    /// "Repeats every Monday", when it has a readable rule.
    public var repeatWords: String? { repeatLabel(recurring, anchor: dueDate) }
}

public struct Suggestion: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let title: String
    public let origin: String
    public let isMaybe: Bool
    public let priority: Int
    public let reason: String
    public let url: URL?
    public let dueDate: String?
    public let project: String?
    /// A question from his list review, not a task to add: accepting one would only make a twin of a task that's already open.
    public let isQuestion: Bool
    /// When the source said it. Nil when the row has no readable date, and then no age is shown.
    public let occurredAt: Date?
    /// The open tasks a question is about, from its labels. Empty for anything else.
    public let aboutTaskIDs: [Int64]

    public init(id: Int64, title: String, origin: String, isMaybe: Bool, priority: Int, reason: String,
                url: URL? = nil, dueDate: String? = nil, project: String? = nil, isQuestion: Bool = false, occurredAt: Date? = nil, aboutTaskIDs: [Int64] = []) {
        self.id = id
        self.title = title
        self.origin = origin
        self.isMaybe = isMaybe
        self.priority = priority
        self.reason = reason
        self.url = url
        self.dueDate = dueDate
        self.project = project
        self.isQuestion = isQuestion
        self.occurredAt = occurredAt
        self.aboutTaskIDs = aboutTaskIDs
    }
}

/// A row of the plan's repo_issues. Text from GitHub is data, so an issue with no usable https link is dropped.
public struct RepoIssue: Identifiable, Equatable, Sendable, Decodable {
    public let repository: String
    public let number: Int
    public let title: String
    public let url: URL

    public var id: String { url.absoluteString }

    enum CodingKeys: String, CodingKey { case repository, number, title, url }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let title = c.lenient(String.self, .title), !title.isEmpty, let number = c.lenient(Int.self, .number),
              let url = TodoDatabase.httpsLink(c.lenient(String.self, .url)) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unusable issue"))
        }
        self.title = title
        self.number = number
        self.url = url
        repository = c.lenient(String.self, .repository) ?? "github"
    }

    public init(repository: String, number: Int, title: String, url: URL) {
        self.repository = repository
        self.number = number
        self.title = title
        self.url = url
    }
}

/// One of today's completed tasks, as the done count read it.
public struct LastCompletion: Equatable, Sendable {
    public var id: Int64
    public var title: String
    public var completedAt: Date
    public init(id: Int64, title: String, completedAt: Date) {
        self.id = id
        self.title = title
        self.completedAt = completedAt
    }
}

public struct PanelSnapshot: Equatable, Sendable {
    /// What the Today lane shows: his picks and anything whose day has come. Every one of them.
    public var today: [TodoTask]
    public var doneToday: Int
    public var waiting: [TodoTask]
    public var later: [TodoTask]
    public var suggestions: [Suggestion]
    public var suggestionsMore: Int
    /// True when a row past the display limit is a real suggestion, so five questions on show don't speak for everything waiting.
    public var hiddenSuggestionIsReal: Bool
    /// Open tasks outside Today that are overdue or due within the 14-day window, soonest first.
    public var dueSoon: [TodoTask]
    /// Every open task id.
    public var openTaskIDs: Set<Int64>
    /// Tasks whose day has come that he's taken out of Today for today. They aren't offered back as suggestions.
    public var keptOutOfToday: Set<Int64> = []
    /// The newest of today's completions, for the pill's "Done: X" when it happened somewhere else.
    public var lastCompletion: LastCompletion?
    /// Subtasks completed today, by the open parent they belong to: the "done" half of a parent's "1/3".
    public var subtasksDoneToday: [Int64: Int] = [:]
    /// True when the tasks table has never had a row of any status: a fresh install. Read from the database each time, never stored.
    public var isBrandNew: Bool = false
    /// Each open task's own sticky ("left off at slide 4"), the newest `task_logs` row with action 'sticky'. Empty ones aren't here.
    public var taskStickies: [Int64: String] = [:]

    public init(today: [TodoTask] = [], doneToday: Int = 0, waiting: [TodoTask] = [],
                later: [TodoTask] = [], suggestions: [Suggestion] = [], suggestionsMore: Int = 0, hiddenSuggestionIsReal: Bool = false,
                dueSoon: [TodoTask] = [], openTaskIDs: Set<Int64>? = nil) {
        self.today = today
        self.doneToday = doneToday
        self.waiting = waiting
        self.later = later
        self.suggestions = suggestions
        self.suggestionsMore = suggestionsMore
        self.hiddenSuggestionIsReal = hiddenSuggestionIsReal
        self.dueSoon = dueSoon
        self.openTaskIDs = openTaskIDs ?? Set(today.map(\.id) + waiting.map(\.id) + later.map(\.id))
    }

    public var openTodayCount: Int { today.count }
    public var todayTotal: Int { openTodayCount + doneToday }
    public var newSuggestionCount: Int { suggestions.count + suggestionsMore }
    /// Count shown in the menu bar: open Today tasks, and nothing else, so it can't read as more than it is.
    public var menuBarCount: Int { openTodayCount }
}
