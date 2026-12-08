// Projects as the mail app's Tasks screen shows them: projects, their steps and what each step waits on, and the writes a click may ask for.
import Foundation

public enum ProjectStatus: String, CaseIterable, Hashable, Sendable {
    case active
    case onHold = "on_hold"
    case done
    case archived
}

/// One project in the sidebar. `icon` is an SF Symbol name; `color` is "#RRGGBB".
public struct ProjectSummary: Identifiable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var icon: String?
    public var color: String?
    public var status: ProjectStatus
    public var openCount: Int
    public var doneCount: Int
    /// The step in progress, when there is one.
    public var nowTitle: String?
    /// Open steps whose every dependency is done.
    public var canStartCount: Int

    public init(id: Int, name: String, icon: String? = nil, color: String? = nil, status: ProjectStatus = .active, openCount: Int = 0,
                doneCount: Int = 0, nowTitle: String? = nil, canStartCount: Int = 0) {
        self.id = id; self.name = name; self.icon = icon; self.color = color; self.status = status; self.openCount = openCount
        self.doneCount = doneCount; self.nowTitle = nowTitle; self.canStartCount = canStartCount
    }
}

public enum StepStatus: String, Hashable, Sendable {
    case todo
    case inProgress = "in_progress"
    case done
    case skipped
}

/// One task, in a project or not. `after` holds the ids it waits on (task_dependencies.dependency_task_id).
public struct ProjectStep: Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    public var status: StepStatus
    public var priority: String
    public var dueDate: String?
    public var dueTime: String?
    public var sortOrder: Int
    public var after: [Int]
    /// An idea: in the project but not placed on the tree yet (section 'someday').
    public var isIdea: Bool
    public var projectID: Int?

    public init(id: Int, title: String, status: StepStatus = .todo, priority: String = "medium", dueDate: String? = nil, dueTime: String? = nil,
                sortOrder: Int = 0, after: [Int] = [], isIdea: Bool = false, projectID: Int? = nil) {
        self.id = id; self.title = title; self.status = status; self.priority = priority; self.dueDate = dueDate; self.dueTime = dueTime
        self.sortOrder = sortOrder; self.after = after; self.isIdea = isIdea; self.projectID = projectID
    }

    public var isOpen: Bool { status == .todo || status == .inProgress }
}

public struct ProjectDetail: Hashable, Sendable {
    public var project: ProjectSummary
    public var steps: [ProjectStep]
    /// Tasks outside this project (in another project or none) that a step here waits on. The tree draws them as entry stubs.
    public var external: [ExternalStep]
    public init(project: ProjectSummary, steps: [ProjectStep], external: [ExternalStep] = []) {
        self.project = project; self.steps = steps; self.external = external
    }
}

/// A task in another project, or in none, that a step in this project waits on.
public struct ExternalStep: Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    public var status: StepStatus
    /// nil when it is in no project.
    public var projectName: String?
    public init(id: Int, title: String, status: StepStatus, projectName: String? = nil) {
        self.id = id; self.title = title; self.status = status; self.projectName = projectName
    }
}

/// Woozy Todo's projects, read and written only through its engine (`woozyctl`), so its rules, change log and Undo hold.
/// Every write runs only from a click or key press. Writes return the engine's change id, for Undo.
public protocol ProjectSource: Sendable {
    func projects(includeArchived: Bool) async throws -> [ProjectSummary]
    func project(id: Int) async throws -> ProjectDetail
    /// Open tasks in no project: errands and one-offs.
    func looseTasks() async throws -> [ProjectStep]

    /// A new project. With `fromTask`, that task becomes the project: its subtasks move in as steps and it becomes the goal.
    func createProject(name: String, icon: String?, color: String?, fromTask: Int?) async throws -> ProjectSummary
    /// Only the fields given change. Status changes the whole project at once.
    func updateProject(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) async throws -> String?
    /// "Not a project": its open steps go back to the plain list and the project is archived. Undo restores both.
    func dissolveProject(id: Int) async throws -> String?

    /// A new step. `idea` puts it in the project's ideas instead of on the tree.
    func addStep(projectID: Int?, title: String, after: [Int], idea: Bool) async throws -> CreatedTask
    func moveTask(id: Int, toProject projectID: Int?) async throws -> String?
    /// Refused (throws MailError) when it would make a loop.
    func addDependency(task: Int, after: Int) async throws -> String?
    func removeDependency(task: Int, after: Int) async throws -> String?
    /// todo, in_progress or done. Done goes through the engine's complete-task.
    func setStatus(task: Int, status: StepStatus) async throws -> String?
    /// Places an idea on the tree (or back): section this_week vs someday.
    func setIdea(task: Int, idea: Bool) async throws -> String?
    func rename(task: Int, title: String) async throws -> String?
    /// Sets a step's due day (`YYYY-MM-DD`, a Sydney day), or clears it with nil. A repeating task refuses to lose its date.
    func setDue(task: Int, day: String?) async throws -> String?
    /// Writes sort_order for these ids in this order.
    func reorder(ids: [Int]) async throws -> String?
    /// Applies several dependency adds and removes and one reorder as one change, for an accepted AI proposal. One Undo reverses it all.
    func applyPlan(add: [StepLink], remove: [StepLink], order: [Int]) async throws -> String?
    func undo(changeID: String) async throws
}

/// "task waits on after".
public struct StepLink: Hashable, Sendable {
    public var task: Int
    public var after: Int
    public init(task: Int, after: Int) { self.task = task; self.after = after }
}

/// What the on-device model proposes for a project's order. Nothing is written until the user clicks Apply.
public struct PlanProposal: Hashable, Sendable {
    public var add: [StepLink]
    public var remove: [StepLink]
    /// Every open step id, in the suggested order.
    public var order: [Int]
    /// New steps it suggests, by title, each with the existing ids it should come after. Added only on Apply.
    public var newSteps: [ProposedStep]
    /// One or two plain sentences on why, shown with the preview.
    public var reason: String

    public init(add: [StepLink] = [], remove: [StepLink] = [], order: [Int] = [], newSteps: [ProposedStep] = [], reason: String = "") {
        self.add = add; self.remove = remove; self.order = order; self.newSteps = newSteps; self.reason = reason
    }
}

public struct ProposedStep: Hashable, Sendable {
    public var title: String
    public var after: [Int]
    public init(title: String, after: [Int]) { self.title = title; self.after = after }
}

/// The on-device model's planning jobs. It has no tools; its answers are validated before anything is shown.
public protocol ProjectPlanning: Sendable {
    var isAvailable: Bool { get }
    /// Orders the open steps and proposes dependencies between them (and at most a few missing steps).
    func proposeOrder(project: ProjectDetail) async throws -> PlanProposal
    /// From a project name and an optional goal sentence, a first set of steps with their dependencies.
    func proposeSteps(name: String, goal: String) async throws -> [ProposedStep]
}
