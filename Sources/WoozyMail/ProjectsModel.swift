// The Tasks screen's state: projects, the open project's tree, loose tasks, table and board views, and every write drawn at once, confirmed through Woozy Todo's engine or rolled back with a reason, with Undo.
import Foundation
import Observation
import WoozyMailCore
import WoozyMailTodo
import WoozyTodoCore

/// Projects from Woozy Todo as the Tasks screen shows them. A write is drawn the moment it is asked for and sent behind it;
/// once the engine has it the screen is read again and a note offers Undo, and when it fails the drawing comes back and the
/// note says why. Nothing here writes except from a click, drag or key press, and the on-device model's proposals change
/// nothing until `applyProposal()`.
@MainActor
@Observable
final class ProjectsModel {
    /// Settings' choices: the app's one store, handed in by AppModel (a store of its own, kept nowhere, when made alone). Read a
    /// preference where it is acted on; never copy it at init. See Preferences.swift for the rule.
    @ObservationIgnored var preferences = Preferences() {
        didSet {
            // A new table sort picked in Settings is worn at once, as the sort the table is in now.
            preferences.onChange { [weak self] key in
                guard let self, key == .tableSort else { return }
                self.table.sort = self.preferences.tableSort
            }
        }
    }

    enum Status: Equatable {
        /// Not read yet.
        case idle
        case ready
        /// Woozy Todo is not installed, or its projects cannot be read.
        case unavailable(String)
    }

    enum Screen: String, CaseIterable, Hashable {
        case tree, table, board
        var label: String {
            switch self {
            case .tree: "Tree"
            case .table: "Table"
            case .board: "Board"
            }
        }
    }

    /// The projects column shows one status at a time. Archived projects are never shown.
    enum ProjectFilter: String, CaseIterable, Hashable {
        case active, onHold, done
        var label: String {
            switch self {
            case .active: "Active"
            case .onHold: "On hold"
            case .done: "Done"
            }
        }
        var status: ProjectStatus {
            switch self {
            case .active: .active
            case .onHold: .onHold
            case .done: .done
            }
        }
    }

    /// Where a task stands: the board's columns and the table's status words.
    enum Standing: String, CaseIterable, Hashable {
        case doingNow, canStart, waiting, done
        var label: String {
            switch self {
            case .doingNow: "Doing now"
            case .canStart: "Can start"
            case .waiting: "Waiting"
            case .done: "Done"
            }
        }
    }

    /// Which tasks the table and board show.
    enum TableScope: Hashable {
        case all
        /// Tasks in no project.
        case loose
        case project(Int)
    }

    enum TableGroup: String, CaseIterable, Hashable {
        case project, status, none
        var label: String {
            switch self {
            case .project: "Project"
            case .status: "Status"
            case .none: "None"
            }
        }
    }

    enum TableSort: String, CaseIterable, Hashable {
        case treeOrder, due, priority, title
        var label: String {
            switch self {
            case .treeOrder: "Tree order"
            case .due: "Due"
            case .priority: "Priority"
            case .title: "Title"
            }
        }
    }

    struct TableState: Equatable {
        var scope: TableScope = .all
        /// nil shows every standing.
        var standing: Standing?
        var group: TableGroup = .project
        var sort: TableSort = .treeOrder
        var hideDone = true
    }

    /// One task in the table or on the board.
    struct TaskRow: Identifiable, Hashable {
        var step: ProjectStep
        /// nil when it is in no project.
        var project: ProjectSummary?
        var standing: Standing
        /// Titles of unfinished steps this task waits on, precomputed once per table/board build.
        var waitingOnNames: [String] = []
        var id: Int { step.id }
    }

    struct TaskSection: Identifiable, Hashable {
        var id: String
        /// Empty when the table is not grouped.
        var title: String
        var project: ProjectSummary?
        var standing: Standing?
        var rows: [TaskRow]
        /// False for the Ideas group: a row dropped there has no standing or project to take.
        var acceptsDrops = true
    }

    struct BoardColumn: Identifiable, Hashable {
        var standing: Standing
        var rows: [TaskRow]
        var id: Standing { standing }
    }

    /// What is being dragged: a step on a tree or table, an idea, or a task in no project.
    enum DragItem: Hashable {
        case step(Int)
        case idea(Int)
        case loose(Int)
        var taskID: Int {
            switch self {
            case .step(let id), .idea(let id), .loose(let id): id
            }
        }
    }

    /// Everything read from the engine, and what is drawn: the same shape, with writes on their way laid over it.
    struct Snapshot: Equatable {
        var projects: [ProjectSummary] = []
        var details: [Int: ProjectDetail] = [:]
        var loose: [ProjectStep] = []
    }

    // MARK: What is shown

    private(set) var status: Status = .idle
    /// What is drawn: the engine's answer with every write still on its way laid over it.
    private(set) var shown = Snapshot() {
        didSet { cachedTaskIndex = nil }
    }
    @ObservationIgnored private var cachedTaskIndex: [Int: (status: StepStatus, title: String)]?
    var projectFilter: ProjectFilter = .active
    private(set) var selectedProjectID: Int?
    /// The open project's flow.
    private(set) var layout: FlowLayout?
    var screen: Screen = .tree {
        didSet {
            guard screen != oldValue else { return }
            closeStep()
            cancelAddAfter()
            directionDefaults?.set(screen.rawValue, forKey: Self.screenKey)
        }
    }
    /// The screen last shown, kept in the defaults for "Tasks opens on: Where you left off" (nothing kept in the demo, tests, pictures).
    static let screenKey = "tasksScreen"
    @ObservationIgnored private var openedThisLaunch = false

    /// The Tasks screen is shown: the first time in a launch it takes Settings' "Tasks opens on" (a fixed screen, or the last one
    /// shown) and "The table is sorted by". After that the person's own switching and sorting rules, as before.
    func tasksShown() {
        guard !openedThisLaunch else { return }
        openedThisLaunch = true
        switch preferences.tasksOpenOn {
        case .tree: screen = .tree
        case .table: screen = .table
        case .board: screen = .board
        case .lastUsed:
            if let kept = directionDefaults?.string(forKey: Self.screenKey), let last = Screen(rawValue: kept) { screen = last }
        }
        table.sort = preferences.tableSort
    }
    var table = TableState()
    /// The step whose floating card is open.
    private(set) var openStepID: Int?
    var dragging: DragItem?
    /// Where a step or idea being dragged over the tree would land: a step, or the first column. Held here, not in the
    /// view, so a still can stage a drag.
    var dropTarget: DropTarget?
    /// The step whose plus is open: a line beside it to type a new step that comes after it.
    private(set) var addingAfterID: Int?
    /// Which way each project's flow runs, as the person last set it, by project id; projects never set take Settings' fixed way, else `defaultDirection`
    /// (the last choice made). Kept in `directionDefaults` (none in the demo, tests and pictures, which run across).
    private(set) var directions: [Int: FlowAxis] = [:]
    private(set) var defaultDirection: FlowAxis = .horizontal
    @ObservationIgnored private var directionDefaults: UserDefaults?
    static let directionsKey = "treeDirections"
    static let directionKey = "treeDirection"

    /// Stages on the flow opened by hand (Show all, or a folded done stage opened), by their card id. Held here, not in the view,
    /// so a still can stage one open.
    var openStages: Set<String> = []

    /// The names given to nodes on the flow, by step id: a stage's name is written on each of its steps. Kept in `labelStore`.
    private(set) var labels: [Int: String] = [:]
    /// The card whose label is being typed in place (a stage's header, or a single card's line). Held here so a still can stage it.
    var editingLabelCardID: String?
    @ObservationIgnored private let labelStore: StepLabelStoring

    enum DropTarget: Hashable {
        case step(Int)
        /// The flow's first column, outside any card: waits on nothing.
        case top
    }
    /// Tasks marked done here this session, with the change that did it and what they were before. The engine keeps a done task
    /// done; undoing that change is the only way back, so only these can be put back to do.
    private(set) var completions: [Int: Completion] = [:]

    struct Completion: Hashable {
        var change: String
        var before: StepStatus
    }

    // MARK: The on-device model

    /// Waiting on the model.
    private(set) var aiBusy = false
    /// A proposed order for the open project, drawn as a preview over the tree until Apply or Cancel.
    private(set) var proposal: PlanProposal?
    private(set) var proposalProjectID: Int?
    /// The open project as it would be with the proposal applied; proposed new steps carry negative ids.
    private(set) var previewDetail: ProjectDetail?
    private(set) var previewLayout: FlowLayout?
    /// Steps the model proposed for a new project, for review before Create. `after` holds indexes into this array.
    private(set) var proposedSteps: [ProposedStep] = []
    /// The name and goal `proposedSteps` were planned from.
    private(set) var plannedFor: (name: String, goal: String)?
    /// The New project or project sheet on show. Held here, not in the column, so a still can stage it.
    var sheet: ProjectSheetTarget?

    /// Set by the app model: a note at the foot of the window, with an optional action.
    @ObservationIgnored var toast: (String, String?, Duration, (() -> Void)?) -> Void = { _, _, _, _ in }
    static let undoGrace: Duration = .seconds(7)

    @ObservationIgnored private let source: ProjectSource?
    @ObservationIgnored private let planner: ProjectPlanning?
    /// What "now" is: the real clock, or a fixed one for stills, so a due date reads as late the same way every time.
    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored private var base = Snapshot()
    @ObservationIgnored private var writes: [Write] = []
    @ObservationIgnored private var counter = 0
    @ObservationIgnored private var startedRead = 0
    @ObservationIgnored private var appliedRead = 0
    @ObservationIgnored private var lastSnapshotFingerprint: String?
    @ObservationIgnored private var isAppActive = true
    @ObservationIgnored private var pollWaiter: Task<Void, Never>?
    @ObservationIgnored private var wokeForDeactivation = false

    private static let maxConcurrentProjectFetches = 4

    private enum ReloadScope {
        case full
        case targeted(projects: Set<Int>, loose: Bool)
    }

    private struct Write {
        var id: Int
        var draw: (inout Snapshot) -> Void
    }

    /// `labelStore` is the file the real app keeps names in; everything else (tests, pictures, the demo) keeps them in memory.
    init(source: ProjectSource? = nil, planner: ProjectPlanning? = nil, clock: @escaping () -> Date = { Date() },
         labelStore: StepLabelStoring = MemoryStepLabelStore()) {
        self.source = source
        self.planner = planner
        self.clock = clock
        self.labelStore = labelStore
        self.labels = labelStore.load()
    }

    /// Today in Sydney, as the engine writes due dates.
    var today: String { LocalTime.dayString(clock()) }

    /// False when there is no Woozy Todo: the Tasks screen then says so instead of drawing projects.
    var isOn: Bool { source != nil }
    /// True when backed by the shared SQLite task database, which debounces its read-only export file.
    var hasDatabaseExport: Bool { source is DatabaseProjects }
    /// False hides every AI button.
    var canPlan: Bool { planner?.isAvailable ?? false }

    /// Flushes any pending debounced read-only export when backed by `DatabaseProjects`.
    func flushDatabaseExport() async {
        if let db = source as? DatabaseProjects {
            await db.flushExport()
        }
    }

    var projects: [ProjectSummary] { shown.projects }
    var loose: [ProjectStep] { shown.loose }
    /// The projects the column lists under the chosen status.
    var visibleProjects: [ProjectSummary] { shown.projects.filter { $0.status == projectFilter.status } }
    func count(_ filter: ProjectFilter) -> Int { shown.projects.filter { $0.status == filter.status }.count }

    var selectedProject: ProjectSummary? {
        guard let selectedProjectID else { return nil }
        return shown.projects.first { $0.id == selectedProjectID } ?? shown.details[selectedProjectID]?.project
    }
    var detail: ProjectDetail? { selectedProjectID.flatMap { shown.details[$0] } }
    func project(_ id: Int?) -> ProjectSummary? {
        guard let id else { return nil }
        return shown.projects.first { $0.id == id } ?? shown.details[id]?.project
    }

    /// The open project's ideas: in it, not on the tree yet.
    var ideas: [ProjectStep] { (detail?.steps ?? []).filter { $0.isIdea && $0.isOpen }.sorted(by: Self.treeOrder) }

    // MARK: Reading

    /// Reads the projects, every listed project's steps and the loose tasks again. A failed read keeps what is drawn and says why.
    func refresh(force: Bool = false) async {
        guard let source else { return }
        if force { lastSnapshotFingerprint = nil }
        startedRead += 1
        let read = startedRead
        do {
            if let db = source as? DatabaseProjects {
                let snap = try await db.projectsSnapshot(includeArchived: false)
                // A slower read that started before one already shown is out of date.
                guard read > appliedRead else { return }
                appliedRead = read
                if !force, lastSnapshotFingerprint == snap.fingerprint, status == .ready {
                    return
                }
                lastSnapshotFingerprint = snap.fingerprint
                let next = Snapshot(projects: snap.projects, details: snap.details, loose: snap.loose)
                applyFullRead(next, list: snap.projects)
                return
            }

            async let listed = source.projects(includeArchived: false)
            async let looseRead = source.looseTasks()
            let list = try await listed
            let looseTasks = try await looseRead
            let ids = list.map(\.id)
            let fetched = await fetchProjectDetails(ids: ids, from: source)
            // A slower read that started before one already shown is out of date.
            guard read > appliedRead else { return }
            appliedRead = read
            var next = Snapshot(projects: list, details: [:], loose: looseTasks)
            for id in ids { next.details[id] = fetched[id] ?? base.details[id] }
            applyFullRead(next, list: list)
        } catch {
            let why = Self.reason(error)
            if status != .unavailable(why) { status = .unavailable(why) }
        }
    }

    private func applyFullRead(_ next: Snapshot, list: [ProjectSummary]) {
        let baseChanged = next != base
        if baseChanged { base = next }
        if status != .ready { status = .ready }
        if baseChanged || !writes.isEmpty { redraw() }
        let ids = list.map(\.id)
        if let selectedProjectID, selectedProjectID > 0, !ids.contains(selectedProjectID) {
            // Archived, dissolved or gone: show the first project instead.
            choose(visibleProjects.first?.id ?? list.first?.id)
        } else if selectedProjectID == nil {
            choose(visibleProjects.first?.id)
        }
    }

    private func fetchProjectDetails(ids: [Int], from source: ProjectSource) async -> [Int: ProjectDetail] {
        guard !ids.isEmpty else { return [:] }
        struct ProjectDetailOutcome: Sendable {
            let id: Int
            let detail: ProjectDetail?
        }
        let limit = min(Self.maxConcurrentProjectFetches, ids.count)
        return await withTaskGroup(of: ProjectDetailOutcome.self) { group in
            var iterator = ids.makeIterator()
            for _ in 0..<limit {
                if let id = iterator.next() {
                    group.addTask { [id] in ProjectDetailOutcome(id: id, detail: try? await source.project(id: id)) }
                }
            }
            var all: [Int: ProjectDetail] = [:]
            while let outcome = await group.next() {
                if let detail = outcome.detail { all[outcome.id] = detail }
                if let nextID = iterator.next() {
                    group.addTask { [nextID] in ProjectDetailOutcome(id: nextID, detail: try? await source.project(id: nextID)) }
                }
            }
            return all
        }
    }

    /// Reloads after a write: uses a single SQLite snapshot for `DatabaseProjects`, or only the affected projects/loose tasks for generic sources.
    private func reload(_ scope: ReloadScope) async {
        guard let source else { return }
        if source is DatabaseProjects || status != .ready {
            await refresh()
            return
        }
        guard case .targeted(let rawProjectIDs, let includeLoose) = scope else {
            await refresh()
            return
        }
        let projectIDs = rawProjectIDs.filter { $0 > 0 }.sorted()
        guard !projectIDs.isEmpty || includeLoose else {
            await refresh()
            return
        }
        startedRead += 1
        let read = startedRead
        do {
            async let fetchedDetails = fetchProjectDetails(ids: projectIDs, from: source)
            let fetchedLoose: [ProjectStep]? = includeLoose ? try await source.looseTasks() : nil
            let details = await fetchedDetails
            guard read > appliedRead else { return }
            appliedRead = read
            var next = base
            for id in projectIDs {
                guard let detail = details[id] else { continue }
                next.details[id] = detail
                if let index = next.projects.firstIndex(where: { $0.id == id }) {
                    next.projects[index] = detail.project
                } else {
                    next.projects.append(detail.project)
                }
            }
            if let fetchedLoose { next.loose = fetchedLoose }
            let baseChanged = next != base
            if baseChanged { base = next }
            if baseChanged || !writes.isEmpty { redraw() }
        } catch {
            await refresh()
        }
    }

    /// Projects whose `external` dependency list references `taskID`, so status/title edits refresh them too.
    private func projectsReferencing(task taskID: Int) -> Set<Int> {
        var ids = Set<Int>()
        for (projectID, detail) in base.details where detail.external.contains(where: { $0.id == taskID }) {
            ids.insert(projectID)
        }
        return ids
    }

    private func reloadScope(forStep step: ProjectStep, includeReferencing: Bool = false) -> ReloadScope {
        var projects = Set<Int>()
        if let projectID = step.projectID, projectID > 0 { projects.insert(projectID) }
        if includeReferencing { projects.formUnion(projectsReferencing(task: step.id)) }
        return .targeted(projects: projects, loose: step.projectID == nil)
    }

    /// Reads one project's steps again.
    private func load(project id: Int) async {
        guard let source, id > 0 else { return }
        let started = startedRead
        guard let detail = try? await source.project(id: id) else { return }
        // A full read started since will bring this and more.
        guard started == startedRead else { return }
        var next = base
        next.details[id] = detail
        if let index = next.projects.firstIndex(where: { $0.id == id }) {
            next.projects[index] = detail.project
        } else {
            next.projects.append(detail.project)
        }
        guard next != base else { return }
        base = next
        redraw()
    }

    /// Tracks app foreground state so polling slows while backgrounded and wakes immediately on return.
    func setAppActive(_ active: Bool) {
        guard isAppActive != active else { return }
        isAppActive = active
        if active {
            wokeForDeactivation = false
            pollWaiter?.cancel()
        } else if pollWaiter != nil {
            wokeForDeactivation = true
            pollWaiter?.cancel()
        }
    }

    private func waitForNextPoll(interval: Duration) async {
        guard !Task.isCancelled else { return }
        let waiter = Task<Void, Never> {
            _ = try? await Task.sleep(for: interval)
        }
        pollWaiter = waiter
        await withTaskCancellationHandler {
            await waiter.value
        } onCancel: {
            waiter.cancel()
        }
        if pollWaiter == waiter { pollWaiter = nil }
    }

    /// While the app runs: read again every so often, so a change made in Woozy Todo or a chat shows here. Only the live app starts this.
    func run(every interval: Duration = .seconds(10), backgroundInterval: Duration = .seconds(60)) async {
        guard source != nil else { return }
        defer { pollWaiter = nil }
        while !Task.isCancelled {
            if wokeForDeactivation {
                wokeForDeactivation = false
            } else {
                await refresh()
            }
            guard !Task.isCancelled else { break }
            let delay = isAppActive ? interval : backgroundInterval
            await waitForNextPoll(interval: delay)
        }
    }

    // MARK: Choosing what is shown

    /// Opens a project's tree. The step card and any AI preview close.
    @discardableResult
    func select(_ id: Int?) -> Task<Void, Never> {
        choose(id)
        guard let id else { return Task {} }
        return Task { [weak self] in await self?.load(project: id) }
    }

    private func choose(_ id: Int?) {
        guard id != selectedProjectID else { return }
        selectedProjectID = id
        closeStep()
        cancelAddAfter()
        cancelProposal()
        relayout()
    }

    func setFilter(_ filter: ProjectFilter) {
        projectFilter = filter
        if let selectedProject, selectedProject.status != filter.status, let first = visibleProjects.first {
            select(first.id)
        }
    }

    func openStep(_ id: Int) {
        if openStepID != id { datePickerStepID = nil }
        openStepID = id
        if addingAfterID != id { cancelAddAfter() }
    }
    func closeStep() {
        if openStepID != nil { openStepID = nil }
        if datePickerStepID != nil { datePickerStepID = nil }
    }

    /// The step whose date picker is open beside its card. Always the open step's: a step's card opens with it.
    private(set) var datePickerStepID: Int?
    /// Opens the step's card with the date picker beside it (Pick a date… on its menu, or the card's Due row).
    func pickDate(for id: Int) {
        openStep(id)
        datePickerStepID = id
    }
    func closeDatePicker() { if datePickerStepID != nil { datePickerStepID = nil } }
    var openStep: ProjectStep? { openStepID.flatMap { step($0) } }

    // MARK: Steps and where they stand

    func step(_ id: Int) -> ProjectStep? { shown.step(id) }

    /// Every task's status and title this screen knows of, including tasks outside a project that something waits on.
    private func taskIndex() -> [Int: (status: StepStatus, title: String)] {
        if let cachedTaskIndex { return cachedTaskIndex }
        var all: [Int: (status: StepStatus, title: String)] = [:]
        for detail in shown.details.values {
            for outside in detail.external { all[outside.id] = (outside.status, outside.title) }
        }
        for detail in shown.details.values {
            for step in detail.steps { all[step.id] = (step.status, step.title) }
        }
        for step in shown.loose { all[step.id] = (step.status, step.title) }
        cachedTaskIndex = all
        return all
    }

    /// Done or skipped: it no longer holds anything up. A task this screen cannot see counts as done, as the tree counts it.
    private static func clears(_ status: StepStatus?) -> Bool { status == nil || status == .done || status == .skipped }

    func standing(_ step: ProjectStep) -> Standing { Self.standing(step, index: taskIndex()) }

    private static func standing(_ step: ProjectStep, index: [Int: (status: StepStatus, title: String)]) -> Standing {
        switch step.status {
        case .done, .skipped: return .done
        case .inProgress: return .doingNow
        case .todo: return step.after.allSatisfy { clears(index[$0]?.status) } ? .canStart : .waiting
        }
    }

    private static func waitingOn(_ step: ProjectStep, index: [Int: (status: StepStatus, title: String)]) -> [String] {
        step.after.compactMap { id in
            guard let entry = index[id], !clears(entry.status) else { return nil }
            return entry.title
        }
    }

    func canStart(_ step: ProjectStep) -> Bool { standing(step) == .canStart }

    /// What this step waits on that is not done yet, as titles.
    func waitingOn(_ step: ProjectStep) -> [String] {
        Self.waitingOn(step, index: taskIndex())
    }

    /// Steps in the open project that wait on this one.
    func unlocks(_ id: Int) -> [ProjectStep] {
        guard let owner = step(id)?.projectID, let steps = shown.details[owner]?.steps else { return [] }
        return steps.filter { $0.after.contains(id) }.sorted(by: Self.treeOrder)
    }

    /// A task's title, whether it is here, in another project, or loose.
    func title(of id: Int) -> String {
        if let step = step(id) { return step.title }
        for detail in shown.details.values { if let outside = detail.external.first(where: { $0.id == id }) { return outside.title } }
        return "task \(id)"
    }

    // MARK: Table and board

    /// Every task the table's scope takes in, with its project, standing and waiting-on titles. Skipped tasks are left out.
    func rows(scope: TableScope) -> [TaskRow] {
        let index = taskIndex()
        var rows: [TaskRow] = []
        if scope != .loose {
            for project in shown.projects {
                if case .project(let only) = scope, only != project.id { continue }
                guard let detail = shown.details[project.id] else { continue }
                for step in detail.steps.sorted(by: Self.treeOrder) where step.status != .skipped {
                    rows.append(TaskRow(step: step, project: project, standing: Self.standing(step, index: index),
                                        waitingOnNames: Self.waitingOn(step, index: index)))
                }
            }
        }
        if scope == .all || scope == .loose {
            for step in shown.loose.sorted(by: Self.treeOrder) where step.status != .skipped {
                rows.append(TaskRow(step: step, project: nil, standing: Self.standing(step, index: index),
                                    waitingOnNames: Self.waitingOn(step, index: index)))
            }
        }
        return rows
    }

    /// The table as drawn: filtered, sorted and grouped.
    var tableSections: [TaskSection] {
        var rows = rows(scope: table.scope)
        if table.hideDone { rows.removeAll { $0.standing == .done } }
        // An idea is not on the tree yet, so it has no standing: a status filter leaves it out.
        if let only = table.standing { rows.removeAll { $0.step.isIdea || $0.standing != only } }
        rows = sorted(rows, by: table.sort)
        switch table.group {
        case .none:
            return rows.isEmpty ? [] : [TaskSection(id: "all", title: "", project: nil, standing: nil, rows: rows)]
        case .status:
            var sections: [TaskSection] = Standing.allCases.compactMap { standing in
                let these = rows.filter { !$0.step.isIdea && $0.standing == standing }
                return these.isEmpty ? nil : TaskSection(id: "status-\(standing.rawValue)", title: standing.label, project: nil, standing: standing, rows: these)
            }
            let ideas = rows.filter { $0.step.isIdea && $0.standing != .done }
            if !ideas.isEmpty {
                sections.append(TaskSection(id: "ideas", title: "Ideas", project: nil, standing: nil, rows: ideas, acceptsDrops: false))
            }
            return sections
        case .project:
            var sections: [TaskSection] = []
            for project in shown.projects {
                let these = rows.filter { $0.project?.id == project.id }
                if !these.isEmpty {
                    sections.append(TaskSection(id: "project-\(project.id)", title: project.name, project: project, standing: nil, rows: these))
                }
            }
            let none = rows.filter { $0.project == nil }
            if !none.isEmpty { sections.append(TaskSection(id: "loose", title: "Not in a project", project: nil, standing: nil, rows: none)) }
            return sections
        }
    }

    /// The board: Doing now, Can start, Waiting, Done. Every column is always there, so any of them takes a drop. Ideas are
    /// off the tree, so they are in no column (the prototype's board leaves them out).
    var boardColumns: [BoardColumn] {
        var rows = sorted(rows(scope: table.scope), by: table.sort).filter { !$0.step.isIdea }
        if table.hideDone { rows.removeAll { $0.standing == .done } }
        return Standing.allCases.map { standing in BoardColumn(standing: standing, rows: rows.filter { $0.standing == standing }) }
    }

    private func sorted(_ rows: [TaskRow], by sort: TableSort) -> [TaskRow] {
        let projectRank = Dictionary(shown.projects.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        func tree(_ a: TaskRow, _ b: TaskRow) -> Bool {
            let pa = a.project.flatMap { projectRank[$0.id] } ?? Int.max
            let pb = b.project.flatMap { projectRank[$0.id] } ?? Int.max
            if pa != pb { return pa < pb }
            return Self.treeOrder(a.step, b.step)
        }
        switch sort {
        case .treeOrder:
            return rows.sorted(by: tree)
        case .due:
            return rows.sorted { a, b in
                let da = (a.step.dueDate ?? "~") + (a.step.dueTime ?? "~"), db = (b.step.dueDate ?? "~") + (b.step.dueTime ?? "~")
                return da != db ? da < db : tree(a, b)
            }
        case .priority:
            return rows.sorted { a, b in
                let pa = Self.priorityRank(a.step.priority), pb = Self.priorityRank(b.step.priority)
                return pa != pb ? pa < pb : tree(a, b)
            }
        case .title:
            return rows.sorted { a, b in
                let order = a.step.title.localizedStandardCompare(b.step.title)
                return order != .orderedSame ? order == .orderedAscending : a.step.id < b.step.id
            }
        }
    }

    static func priorityRank(_ priority: String) -> Int {
        switch priority.lowercased() {
        case "urgent", "critical": 0
        case "high": 1
        case "low": 3
        default: 2
        }
    }

    /// The engine's sort order, then id, so the same steps always come out the same way.
    static func treeOrder(_ a: ProjectStep, _ b: ProjectStep) -> Bool {
        a.sortOrder != b.sortOrder ? a.sortOrder < b.sortOrder : a.id < b.id
    }

    // MARK: Writes to projects

    /// A new project from the sheet. `steps` are the model's proposed steps the user reviewed and kept (pass `proposedSteps`
    /// on Create); they are added with it, each after what it waits on. The new project opens. Nothing the model proposed is
    /// written except through this click or `applyProposal()`.
    @discardableResult
    func createProject(name: String, icon: String?, color: String?, steps planned: [ProposedStep] = []) -> Task<Void, Never> {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let source, !name.isEmpty else { return Task {} }
        proposedSteps = []
        let stand = nextStandIn()
        let standIDs = planned.map { _ in nextStandIn() }
        let summary = ProjectSummary(id: stand, name: name, icon: icon, color: color, status: .active, openCount: planned.count)
        let standIns = planned.enumerated().map { index, step in
            ProjectStep(id: standIDs[index], title: step.title, sortOrder: index,
                        after: step.after.filter { standIDs.indices.contains($0) }.map { standIDs[$0] }, projectID: stand)
        }
        projectFilter = .active
        let previous = selectedProjectID
        var created: Int?
        var missed = false
        let task = perform(failed: "Couldn't make it.", draw: { shown in
            shown.projects.insert(summary, at: 0)
            shown.details[stand] = ProjectDetail(project: summary, steps: standIns)
        }, body: { changes in
            let project = try await source.createProject(name: name, icon: icon, color: color, fromTask: nil)
            created = project.id
            // The project is made: a step that will not add is said so, never taken as the whole thing failing.
            do {
                var ids: [Int: Int] = [:]
                for index in Self.dependencyOrder(planned) {
                    let after = planned[index].after.compactMap { ids[$0] }
                    let made = try await source.addStep(projectID: project.id, title: planned[index].title, after: after, idea: false)
                    changes.add(made.changeID)
                    ids[index] = made.id
                }
            } catch {
                missed = true
            }
        }, done: { [weak self] _ in
            if let self, let created, self.selectedProjectID == stand { self.choose(created); self.relayout() }
            // The engine gives no change id for a new project, so it has no Undo; "Not a project" takes it back.
            if missed { return (Self.short(name, 24) + " is a project; some steps didn't add", false) }
            return (Self.short(name, 40) + " is a project", false)
        }, failedCleanup: { [weak self] in
            if let self, self.selectedProjectID == stand { self.choose(previous) }
        })
        choose(stand)
        relayout()
        return task
    }

    /// "Make it a project" on a loose task: it becomes the project's goal and its subtasks its steps.
    @discardableResult
    func makeProject(fromTask id: Int) -> Task<Void, Never> {
        guard let source, let task = step(id) else { return Task {} }
        let stand = nextStandIn()
        let summary = ProjectSummary(id: stand, name: task.title, status: .active, openCount: 1)
        let previous = selectedProjectID
        var created: Int?
        projectFilter = .active
        let write = perform(failed: "Couldn't make it a project.", draw: { shown in
            guard var moved = shown.take(id) else { return }
            moved.projectID = stand
            shown.projects.insert(summary, at: 0)
            shown.details[stand] = ProjectDetail(project: summary, steps: [moved])
        }, body: { _ in
            created = try await source.createProject(name: task.title, icon: nil, color: nil, fromTask: id).id
        }, done: { [weak self] _ in
            if let self, let created, self.selectedProjectID == stand { self.choose(created); self.relayout() }
            return (Self.short(task.title, 40) + " is a project", false)
        }, failedCleanup: { [weak self] in
            if let self, self.selectedProjectID == stand { self.choose(previous) }
        })
        choose(stand)
        relayout()
        return write
    }

    @discardableResult
    func renameProject(_ id: Int, to name: String) -> Task<Void, Never> {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let source, !name.isEmpty, project(id)?.name != name else { return Task {} }
        return perform(failed: "Couldn't rename it.", reload: .targeted(projects: [id], loose: false), draw: { $0.updateProject(id) { $0.name = name } }, body: { changes in
            changes.add(try await source.updateProject(id: id, name: name, icon: nil, color: nil, status: nil))
        }, done: { _ in ("Renamed to " + Self.short(name, 40), true) })
    }

    @discardableResult
    func setLook(project id: Int, icon: String?, color: String?) -> Task<Void, Never> {
        guard let source else { return Task {} }
        return perform(failed: "Couldn't change it.", reload: .targeted(projects: [id], loose: false), draw: { shown in
            shown.updateProject(id) { project in
                if let icon { project.icon = icon }
                if let color { project.color = color }
            }
        }, body: { changes in
            changes.add(try await source.updateProject(id: id, name: nil, icon: icon, color: color, status: nil))
        }, done: { _ in ("Icon and colour changed", true) })
    }

    /// The whole project's status at once. Its tasks are not changed; on hold, done and archived projects leave the picks.
    @discardableResult
    func setStatus(project id: Int, _ status: ProjectStatus) -> Task<Void, Never> {
        guard let source, let name = project(id)?.name, project(id)?.status != status else { return Task {} }
        let scope: ReloadScope = status == .archived ? .full : .targeted(projects: [id], loose: false)
        return perform(failed: "Couldn't change it.", reload: scope, draw: { $0.updateProject(id) { $0.status = status } }, body: { changes in
            changes.add(try await source.updateProject(id: id, name: nil, icon: nil, color: nil, status: status))
        }, done: { _ in
            let word = switch status {
            case .active: "active again"
            case .onHold: "on hold"
            case .done: "done"
            case .archived: "archived"
            }
            return (Self.short(name, 36) + " " + word, true)
        })
    }

    /// "Not a project": its open steps go back to the plain list and the project is archived. Undo restores both.
    @discardableResult
    func notAProject(_ id: Int) -> Task<Void, Never> {
        guard let source, let name = project(id)?.name else { return Task {} }
        return perform(failed: "Couldn't change it.", draw: { shown in
            let steps = shown.details[id]?.steps ?? []
            shown.projects.removeAll { $0.id == id }
            shown.details[id] = nil
            for var step in steps where step.isOpen {
                step.projectID = nil
                step.isIdea = false
                shown.loose.append(step)
            }
        }, body: { changes in
            changes.add(try await source.dissolveProject(id: id))
        }, done: { _ in ("Not a project: " + Self.short(name, 40), true) })
    }

    // MARK: Writes to steps

    /// A new step. With `after` it waits on those; `idea` puts it in the project's ideas instead of on the tree.
    @discardableResult
    func addStep(_ title: String, project projectID: Int?, after: [Int] = [], idea: Bool = false) -> Task<Void, Never> {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let source, !title.isEmpty, projectID.map({ $0 > 0 }) ?? true else { return Task {} }
        let stand = nextStandIn()
        let order = (projectID.flatMap { shown.details[$0]?.steps.map(\.sortOrder).max() } ?? -1) + 1
        let step = ProjectStep(id: stand, title: title, sortOrder: order, after: after, isIdea: idea, projectID: projectID)
        let scope: ReloadScope = projectID.map { .targeted(projects: [$0], loose: false) } ?? .targeted(projects: [], loose: true)
        return perform(failed: "Couldn't add it.", reload: scope, draw: { shown in
            shown.put(step)
            if let projectID { shown.updateProject(projectID) { $0.openCount += 1 } }
        }, body: { changes in
            changes.add(try await source.addStep(projectID: projectID, title: title, after: after, idea: idea).changeID)
        }, done: { _ in ((idea ? "Idea added: " : "Added: ") + Self.short(title, 40), true) })
    }

    /// Add after on the step card: a new step that waits on this one.
    @discardableResult
    func addAfter(_ id: Int, title: String) -> Task<Void, Never> {
        guard let step = step(id) else { return Task {} }
        return addStep(title, project: step.projectID, after: [id])
    }

    /// Add beside on the step card: a new step that waits on what this one waits on, so it runs alongside.
    @discardableResult
    func addBeside(_ id: Int, title: String) -> Task<Void, Never> {
        guard let step = step(id) else { return Task {} }
        return addStep(title, project: step.projectID, after: step.after)
    }

    /// The plus by a step on the tree: opens a line under it for a new step after it. The step's card closes, so the two
    /// never cover each other.
    func beginAddAfter(_ id: Int) {
        guard id > 0, step(id) != nil, proposal == nil else { return }
        closeStep()
        addingAfterID = id
    }

    func cancelAddAfter() { if addingAfterID != nil { addingAfterID = nil } }

    /// Return on the plus's line: a new step after that step. Empty adds nothing and leaves the line open.
    @discardableResult
    func addAfterFromPlus(_ title: String) -> Task<Void, Never> {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = addingAfterID, !title.isEmpty else { return Task {} }
        addingAfterID = nil
        return addAfter(id, title: title)
    }

    /// What moving a step after `target` (nil: the first column, waiting on nothing) would do, by the tree's own rules.
    func moveVerdict(_ id: Int, after target: Int?) -> StepMove.Verdict {
        guard let step = step(id), let projectID = step.projectID, let detail = shown.details[projectID] else { return .refused(.notOnTree) }
        return StepMove.plan(moving: id, after: target, steps: detail.steps)
    }

    /// A step dragged on the tree and dropped on another (or on the top, nil): it comes after that step alone, which moves it into
    /// that step's branch. One change, one Undo. A drop the rules refuse writes nothing.
    @discardableResult
    func moveStep(_ id: Int, after target: Int?) -> Task<Void, Never> {
        guard let source, let step = step(id), case .move(let add, let remove) = moveVerdict(id, after: target) else { return Task {} }
        let words = target.map { "Moved after " + Self.short(title(of: $0), 44) } ?? "Waits on nothing now"
        if openStepID == id { closeStep() }
        return perform(failed: "Couldn't move it.", reload: reloadScope(forStep: step), draw: { shown in
            shown.updateStep(id) { $0.after = StepMove.applied($0.after, add: add, remove: remove) }
        }, body: { changes in
            changes.add(try await source.applyPlan(add: add, remove: remove, order: []))
        }, done: { _ in (words, true) })
    }

    /// Moves a task into a project, or out of every project with nil. What it waits on is kept.
    @discardableResult
    func move(_ id: Int, toProject projectID: Int?) -> Task<Void, Never> {
        guard let source, let step = step(id), step.projectID != projectID, projectID.map({ $0 > 0 }) ?? true else { return Task {} }
        let from = step.projectID
        let fromName = project(from)?.name
        let toName = project(projectID)?.name
        var affected = projectsReferencing(task: id)
        if let from, from > 0 { affected.insert(from) }
        if let projectID, projectID > 0 { affected.insert(projectID) }
        let scope = ReloadScope.targeted(projects: affected, loose: from == nil || projectID == nil)
        if openStepID == id { closeStep() }
        return perform(failed: "Couldn't move it.", reload: scope, draw: { shown in
            guard var moved = shown.take(id) else { return }
            moved.projectID = projectID
            if projectID == nil { moved.isIdea = false }
            shown.put(moved)
            let open = moved.isOpen
            if let from { shown.updateProject(from) { project in if open { project.openCount -= 1 } else { project.doneCount -= 1 } } }
            if let projectID { shown.updateProject(projectID) { project in if open { project.openCount += 1 } else { project.doneCount += 1 } } }
        }, body: { changes in
            changes.add(try await source.moveTask(id: id, toProject: projectID))
        }, done: { _ in
            if let toName { return ("Moved to " + Self.short(toName, 40), true) }
            return ("Removed from " + Self.short(fromName ?? "the project", 40), true)
        })
    }

    /// "Remove from project" on the step card: nothing is deleted, the task goes back to the plain list.
    @discardableResult
    func removeFromProject(_ id: Int) -> Task<Void, Never> { move(id, toProject: nil) }

    /// `task` waits on `after` from now on. The engine refuses a loop and the note says so.
    @discardableResult
    func addDependency(task: Int, after: Int) -> Task<Void, Never> {
        guard let source, task != after, let step = step(task), !step.after.contains(after) else { return Task {} }
        let afterTitle = title(of: after)
        return perform(failed: "Couldn't link them.", reload: reloadScope(forStep: step), draw: { $0.updateStep(task) { $0.after.append(after) } }, body: { changes in
            changes.add(try await source.addDependency(task: task, after: after))
        }, done: { _ in ("Now after " + Self.short(afterTitle, 44), true) })
    }

    @discardableResult
    func removeDependency(task: Int, after: Int) -> Task<Void, Never> {
        guard let source, let step = step(task), step.after.contains(after) else { return Task {} }
        let afterTitle = title(of: after)
        return perform(failed: "Couldn't unlink them.", reload: reloadScope(forStep: step), draw: { $0.updateStep(task) { $0.after.removeAll { $0 == after } } }, body: { changes in
            changes.add(try await source.removeDependency(task: task, after: after))
        }, done: { _ in ("No longer after " + Self.short(afterTitle, 40), true) })
    }

    /// Done, Doing now or back to to-do. Done is only ever this explicit action.
    @discardableResult
    func setStatus(task id: Int, _ status: StepStatus) -> Task<Void, Never> {
        guard let source, let step = step(id), step.status != status, status != .skipped else { return Task {} }
        let was = step.status
        if was == .done { return reopen(step, as: status) }
        return perform(failed: "Couldn't change it.", reload: reloadScope(forStep: step, includeReferencing: true), draw: { shown in
            shown.updateStep(id) { $0.status = status }
            if let owner = step.projectID {
                shown.updateProject(owner) { project in
                    if was == .done { project.doneCount -= 1; project.openCount += 1 }
                    if status == .done { project.doneCount += 1; project.openCount -= 1 }
                    if status == .inProgress { project.nowTitle = step.title }
                }
            }
        }, body: { [weak self] changes in
            let change = try await source.setStatus(task: id, status: status)
            changes.add(change)
            if status == .done, let change { self?.completions[id] = Completion(change: change, before: was) }
        }, done: { _ in
            let word = switch status {
            case .done: "Done: "
            case .inProgress: "Doing now: "
            default: was == .done ? "Not done: " : "Not started: "
            }
            return (word + Self.short(step.title, 44), true)
        })
    }

    /// Not started to Doing now, in one click: the card's Start, a can-start step's circle on the tree, its right-click menu.
    @discardableResult
    func start(_ id: Int) -> Task<Void, Never> { setStatus(task: id, .inProgress) }

    /// Whether a done task can be put back to do: only one marked done here this session (see `completions`).
    func canReopen(_ id: Int) -> Bool { completions[id] != nil }

    /// A done task back to do or doing: the engine keeps done tasks done, so this undoes the click that finished it, then sets
    /// the status asked for when that differs from what it was before.
    private func reopen(_ step: ProjectStep, as status: StepStatus) -> Task<Void, Never> {
        guard let source, let completion = completions[step.id] else {
            toast("Done stays done. Use Undo straight after to take it back.", nil, .seconds(5), nil)
            return Task {}
        }
        let id = step.id
        return perform(failed: "Couldn't put it back.", reload: reloadScope(forStep: step, includeReferencing: true), draw: { shown in
            shown.updateStep(id) { $0.status = status }
            if let owner = step.projectID {
                shown.updateProject(owner) { project in
                    project.doneCount -= 1
                    project.openCount += 1
                    if status == .inProgress { project.nowTitle = step.title }
                }
            }
        }, body: { [weak self] changes in
            try await source.undo(changeID: completion.change)
            if status != completion.before {
                do {
                    changes.add(try await source.setStatus(task: id, status: status))
                } catch {
                    // Undo already landed in SQLite; clear stale completion and reload so UI reflects the true DB state.
                    self?.completions[id] = nil
                    await self?.refresh(force: true)
                    throw error
                }
            }
            self?.completions[id] = nil
        }, done: { _ in ("Not done: " + Self.short(step.title, 44), false) })
    }

    /// Puts an idea on the tree (off) or back among the ideas (on).
    @discardableResult
    func setIdea(_ id: Int, idea: Bool) -> Task<Void, Never> {
        guard id > 0, let source, let step = step(id), step.isIdea != idea else { return Task {} }
        return perform(failed: "Couldn't move it.", reload: reloadScope(forStep: step), draw: { $0.updateStep(id) { $0.isIdea = idea } }, body: { changes in
            changes.add(try await source.setIdea(task: id, idea: idea))
        }, done: { _ in (idea ? "Moved to ideas" : "Put on the tree", true) })
    }

    /// An idea dropped on a step: it goes on the tree after that step (the idea waits on the step). One Undo takes back both.
    @discardableResult
    func placeIdea(_ idea: Int, after stepID: Int) -> Task<Void, Never> {
        guard let source, idea != stepID, let it = step(idea), it.isIdea else { return Task {} }
        let stepTitle = title(of: stepID)
        let linked = it.after.contains(stepID)
        return perform(failed: "Couldn't place it.", reload: reloadScope(forStep: it), draw: { shown in
            shown.updateStep(idea) { step in
                step.isIdea = false
                if !linked { step.after.append(stepID) }
            }
        }, body: { changes in
            changes.add(try await source.setIdea(task: idea, idea: false))
            if !linked { changes.add(try await source.addDependency(task: idea, after: stepID)) }
        }, done: { _ in ("Put after " + Self.short(stepTitle, 44), true) })
    }

    @discardableResult
    func rename(task id: Int, to title: String) -> Task<Void, Never> {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let source, !title.isEmpty, let step = step(id), step.title != title else { return Task {} }
        return perform(failed: "Couldn't rename it.", reload: reloadScope(forStep: step, includeReferencing: true), draw: { $0.updateStep(id) { $0.title = title } }, body: { changes in
            changes.add(try await source.rename(task: id, title: title))
        }, done: { _ in ("Renamed to " + Self.short(title, 40), true) })
    }

    /// A due day for a step (a Sydney day, `YYYY-MM-DD`), or none with nil. Drawn at once, confirmed by the source, with Undo.
    @discardableResult
    func setDue(task id: Int, day: String?) -> Task<Void, Never> {
        guard let source, let step = step(id), step.dueDate != day else { return Task {} }
        return perform(failed: "Couldn't change the date.", reload: reloadScope(forStep: step), draw: { shown in
            shown.updateStep(id) { step in
                step.dueDate = day
                if day == nil { step.dueTime = nil }
            }
        }, body: { changes in
            changes.add(try await source.setDue(task: id, day: day))
        }, done: { _ in
            guard let day else { return ("No date for " + Self.short(step.title, 40), true) }
            return ("Due " + (FlowWords.due(day) ?? day) + ": " + Self.short(step.title, 36), true)
        })
    }

    /// The days the due menu offers, as Sydney days from the model's clock: today, tomorrow, and a week on.
    var duePicks: (today: String, tomorrow: String, nextWeek: String) {
        let now = clock()
        func day(_ offset: Int) -> String { LocalTime.dayString(LocalTime.calendar.date(byAdding: .day, value: offset, to: now) ?? now) }
        return (day(0), day(1), day(7))
    }

    /// What a typed date means, in words, for the date popover: "fri", "tomorrow", "9 dec". Nil when it is not a date.
    func dueFromText(_ text: String) -> String? { Self.dueDay(from: text, now: clock()) }

    /// The day typed words name, through the to-do bar's own parser (a title needs two words, so the words ride on one).
    static func dueDay(from text: String, now: Date) -> String? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        return parseDueText("Step by " + words, now: now).dueDate
    }

    /// Writes this order as the tasks' sort order.
    @discardableResult
    func reorder(_ ids: [Int]) -> Task<Void, Never> {
        let ids = ids.filter { $0 > 0 }
        guard let source, !ids.isEmpty else { return Task {} }
        var affected = Set<Int>()
        var includesLoose = false
        for id in ids {
            if let projectID = step(id)?.projectID, projectID > 0 { affected.insert(projectID) }
            else { includesLoose = true }
        }
        return perform(failed: "Couldn't reorder them.", reload: .targeted(projects: affected, loose: includesLoose), draw: { shown in
            for (index, id) in ids.enumerated() { shown.updateStep(id) { $0.sortOrder = index } }
        }, body: { changes in
            changes.add(try await source.reorder(ids: ids))
        }, done: { _ in ("Reordered", true) })
    }

    // MARK: Drag and drop

    func beginDrag(_ item: DragItem) {
        dragging = item
        dropTarget = nil
    }
    func endDrag() {
        dragging = nil
        dropTarget = nil
    }

    /// For a drop target's `isTargeted`: sets or clears this one as where the drag would land.
    func target(_ target: DropTarget, _ on: Bool) {
        if on { dropTarget = target } else if dropTarget == target { dropTarget = nil }
    }

    /// Whether what is being dragged may land here, and what it would do: a step moves after it, an idea is placed after it.
    func dropVerdict(on target: DropTarget) -> StepMove.Verdict? {
        switch (dragging, target) {
        case (.step(let id), .step(let on)): moveVerdict(id, after: on)
        case (.step(let id), .top): moveVerdict(id, after: nil)
        case (.idea(let id), .step(let on)): id == on ? .refused(.itself) : .move(add: [StepLink(task: id, after: on)], remove: [])
        default: nil
        }
    }

    /// The text a drag carries is the task's title. A drop counts only when that text is the dragged task's own: a drag that
    /// was cancelled (SwiftUI never says so, so `dragging` stays set) or text dragged in from another app then changes nothing
    /// and clears the stale drag.
    func dropMatches(_ text: String?) -> DragItem? {
        guard let item = dragging else { return nil }
        guard let text, let step = step(item.taskID), text == step.title else {
            endDrag()
            return nil
        }
        return item
    }

    /// For a view's `onDrop`: reads the dropped text and runs `act` only when it is the drag that started here.
    func receive(_ providers: [NSItemProvider], _ act: @escaping @MainActor (DragItem) -> Void) -> Bool {
        guard dragging != nil, let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            let text = (object as? NSString).map { String($0) }
            Task { @MainActor [weak self] in
                guard let self, let item = self.dropMatches(text) else { return }
                act(item)
            }
        }
        return true
    }

    /// A task dropped on a project in the column, or on "Not in a project" with nil.
    @discardableResult
    func drop(onProject projectID: Int?) -> Task<Void, Never> {
        guard let item = dragging else { return Task {} }
        endDrag()
        return move(item.taskID, toProject: projectID)
    }

    /// An idea or a step dropped on a step on the tree: the idea goes on the tree after it; the step moves after it.
    @discardableResult
    func drop(onStep stepID: Int) -> Task<Void, Never> {
        let item = dragging
        endDrag()
        switch item {
        case .idea(let idea): return placeIdea(idea, after: stepID)
        case .step(let id): return moveStep(id, after: stepID)
        default: return Task {}
        }
    }

    /// A step dropped in the flow's first column, outside any card: it waits on nothing in the project.
    @discardableResult
    func dropOnTop() -> Task<Void, Never> {
        guard case .step(let id) = dragging else { endDrag(); return Task {} }
        endDrag()
        return moveStep(id, after: nil)
    }

    /// A card dropped in a board column. Doing now starts it, Done completes it, Can start takes it back to to-do. Waiting
    /// cannot be made by a drop (a task waits only on something), so a drop there only takes a started or done task back.
    @discardableResult
    func drop(task id: Int, on standing: Standing) -> Task<Void, Never> {
        dragging = nil
        guard let step = step(id) else { return Task {} }
        switch standing {
        case .doingNow: return setStatus(task: id, .inProgress)
        case .done: return setStatus(task: id, .done)
        case .canStart, .waiting: return step.status == .todo ? Task {} : setStatus(task: id, .todo)
        }
    }

    // MARK: The on-device model

    /// "Sort with AI": asks the model for an order and dependencies for the open project and shows them as a preview.
    /// Nothing is written until Apply.
    @discardableResult
    func sortWithAI() -> Task<Void, Never> {
        guard let planner, planner.isAvailable, !aiBusy, let detail, detail.project.id > 0 else { return Task {} }
        let projectID = detail.project.id
        aiBusy = true
        closeStep()
        cancelAddAfter()
        return Task { [weak self] in
            do {
                let proposal = try await planner.proposeOrder(project: detail)
                guard let self else { return }
                self.aiBusy = false
                // Another project opened while it thought: the answer is for one no longer on screen.
                guard self.selectedProjectID == projectID else { return }
                self.proposal = proposal
                self.proposalProjectID = projectID
                self.relayout()
            } catch {
                guard let self else { return }
                self.aiBusy = false
                self.toast("Couldn't sort it. \(Self.reason(error))", nil, .seconds(6), nil)
            }
        }
    }

    /// Links in the preview that are new, and ones it takes away.
    var proposedAdds: Set<StepLink> { Set(proposal?.add ?? []) }
    var proposedRemoves: Set<StepLink> { Set(proposal?.remove ?? []) }

    func cancelProposal() {
        guard proposal != nil || previewDetail != nil else { return }
        proposal = nil
        proposalProjectID = nil
        previewDetail = nil
        previewLayout = nil
    }

    /// Apply on the preview: new steps are added, then the links and the order are written as one change. One Undo reverses all.
    @discardableResult
    func applyProposal() -> Task<Void, Never> {
        guard let source, let proposal, let projectID = proposalProjectID, let detail = shown.details[projectID] else { return Task {} }
        cancelProposal()
        // Steps may have changed since the model looked: anything it names that is gone is dropped.
        let ids = Set(detail.steps.map(\.id))
        let add = proposal.add.filter { ids.contains($0.task) && ids.contains($0.after) && $0.task != $0.after }
        let remove = proposal.remove.filter { ids.contains($0.task) && ids.contains($0.after) }
        let order = proposal.order.filter { ids.contains($0) }
        let newSteps = proposal.newSteps.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { ProposedStep(title: $0.title, after: $0.after.filter { ids.contains($0) }) }
        let stand = nextStandIn()
        let projectName = detail.project.name
        return perform(failed: "Couldn't apply it.", reload: .targeted(projects: [projectID], loose: false), draw: { shown in
            Self.lay(add: add, remove: remove, order: order, newSteps: newSteps, standIn: stand, onto: &shown.details[projectID])
        }, body: { changes in
            for step in newSteps {
                changes.add(try await source.addStep(projectID: projectID, title: step.title, after: step.after, idea: false).changeID)
            }
            if !add.isEmpty || !remove.isEmpty || !order.isEmpty {
                changes.add(try await source.applyPlan(add: add, remove: remove, order: order))
            }
        }, done: { _ in ("Sorted " + Self.short(projectName, 44), true) })
    }

    /// "Plan it with AI" in the New project sheet: proposed steps to review before Create.
    @discardableResult
    func planSteps(name: String, goal: String) -> Task<Void, Never> {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let planner, planner.isAvailable, !aiBusy, !name.isEmpty else { return Task {} }
        aiBusy = true
        proposedSteps = []
        return Task { [weak self] in
            do {
                let goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
                let steps = try await planner.proposeSteps(name: name, goal: goal)
                guard let self else { return }
                self.aiBusy = false
                self.proposedSteps = steps
                self.plannedFor = (name, goal)
            } catch {
                guard let self else { return }
                self.aiBusy = false
                self.toast("Couldn't plan it. \(Self.reason(error))", nil, .seconds(6), nil)
            }
        }
    }

    /// Takes one proposed step out of the review; links to it are dropped and later indexes shift down.
    func removeProposedStep(at index: Int) {
        guard proposedSteps.indices.contains(index) else { return }
        proposedSteps.remove(at: index)
        proposedSteps = proposedSteps.map { step in
            ProposedStep(title: step.title, after: step.after.compactMap { $0 == index ? nil : ($0 > index ? $0 - 1 : $0) })
        }
    }

    func renameProposedStep(at index: Int, to title: String) {
        guard proposedSteps.indices.contains(index) else { return }
        proposedSteps[index].title = title
    }

    func clearProposedSteps() {
        proposedSteps = []
        plannedFor = nil
    }

    /// Opens the project sheet. A new project starts with no steps planned.
    func openSheet(_ target: ProjectSheetTarget) {
        if target == .new { clearProposedSteps() }
        sheet = target
    }

    // MARK: The engine behind every write

    /// Collects the engine's change ids as a write goes, for Undo and for taking back a write that failed part-way.
    @MainActor
    private final class Changes {
        var ids: [String] = []
        func add(_ id: String?) { if let id { ids.append(id) } }
    }

    /// Draws a write at once, then sends it. On success the screen is read again and the note offers Undo (when `done` says
    /// so and the engine gave a change id); on failure whatever part went through is undone, the drawing comes back, and the
    /// note says why.
    private func perform(failed: String, reload scope: ReloadScope = .full, draw: @escaping (inout Snapshot) -> Void,
                         body: @escaping @MainActor (Changes) async throws -> Void,
                         done: @escaping @MainActor ([String]) -> (String, Bool),
                         failedCleanup: (@MainActor () -> Void)? = nil) -> Task<Void, Never> {
        counter += 1
        let id = counter
        writes.append(Write(id: id, draw: draw))
        redraw()
        return Task { [weak self] in
            let changes = Changes()
            do {
                try await body(changes)
                guard let self else { return }
                await self.reload(scope)
                self.finish(id)
                let (text, undoable) = done(changes.ids)
                let ids = changes.ids
                if undoable, !ids.isEmpty {
                    self.toast(text, "Undo", Self.undoGrace) { [weak self] in
                        Task { await self?.undo(ids) }
                    }
                } else {
                    self.toast(text, nil, .seconds(4), nil)
                }
            } catch {
                guard let self else { return }
                if let source = self.source, !changes.ids.isEmpty {
                    for change in changes.ids.reversed() { try? await source.undo(changeID: change) }
                    await self.reload(scope)
                }
                self.finish(id)
                failedCleanup?()
                self.toast("\(failed) \(Self.reason(error))", nil, .seconds(6), nil)
            }
        }
    }

    private func finish(_ write: Int) {
        writes.removeAll { $0.id == write }
        redraw()
    }

    /// Undo on a note: every change of that write, newest first.
    func undo(_ changeIDs: [String]) async {
        guard let source else { return }
        for change in changeIDs.reversed() {
            do {
                try await source.undo(changeID: change)
            } catch {
                await refresh()
                toast("Couldn't undo. \(Self.reason(error))", nil, .seconds(6), nil)
                return
            }
        }
        completions = completions.filter { !changeIDs.contains($0.value.change) }
        await refresh()
    }

    private func redraw() {
        var next = base
        for write in writes { write.draw(&next) }
        if next != shown {
            shown = next
            relayout()
        }
        if let openStepID, shown.step(openStepID) == nil { self.openStepID = nil }
    }

    private func nextStandIn() -> Int {
        counter += 1
        return -counter
    }

    // MARK: Direction

    /// Reads the directions kept in these defaults, and keeps later choices there.
    func useDefaults(_ defaults: UserDefaults?) {
        directionDefaults = defaults
        guard let defaults else { return }
        defaultDirection = FlowAxis(rawValue: defaults.string(forKey: Self.directionKey) ?? "") ?? .horizontal
        let kept = defaults.dictionary(forKey: Self.directionsKey) as? [String: String] ?? [:]
        directions = Dictionary(uniqueKeysWithValues: kept.compactMap { key, value in
            guard let id = Int(key), let axis = FlowAxis(rawValue: value) else { return nil }
            return (id, axis)
        })
    }

    /// Which way a project's flow runs.
    func direction(for projectID: Int?) -> FlowAxis {
        projectID.flatMap { directions[$0] } ?? preferences.treeDirection.axis ?? defaultDirection
    }

    /// Which way the open project's flow runs.
    var direction: FlowAxis { direction(for: selectedProjectID) }

    /// Sets the open project's flow to run this way, and makes it the way for projects never set.
    func setDirection(_ axis: FlowAxis) {
        if let id = selectedProjectID { directions[id] = axis }
        defaultDirection = axis
        guard let defaults = directionDefaults else { return }
        defaults.set(axis.rawValue, forKey: Self.directionKey)
        defaults.set(Dictionary(uniqueKeysWithValues: directions.map { (String($0.key), $0.value.rawValue) }), forKey: Self.directionsKey)
    }

    // MARK: Labels

    /// The name a card shows: a single card's own, or the one most of a stage's steps carry (ties: the lowest step id's).
    func label(for card: FlowLayout.Card) -> String? {
        card.kind == .outside ? nil : StepLabels.stageLabel(members: card.stepIDs, labels: labels)
    }

    /// The name of the card a step is drawn on.
    func label(ofStep id: Int) -> String? { layout?.card(of: id).flatMap(label(for:)) }

    /// Names a card, or with nil or only spaces takes its name away: written on every step of it. Nothing else is touched, and
    /// the task database never is.
    func setLabel(_ raw: String?, for card: FlowLayout.Card) {
        let clean = StepLabels.clean(raw)
        var next = labels
        for id in card.stepIDs where id > 0 { next[id] = clean }
        commit(next)
    }

    func setLabel(_ raw: String?, forStep id: Int) {
        if let card = layout?.card(of: id) { setLabel(raw, for: card) }
    }

    private func commit(_ next: [Int: String]) {
        guard next != labels else { return }
        labels = next
        labelStore.save(next)
    }

    /// A step added to a named stage takes its name, so the stage keeps showing it if it later splits.
    private func adoptStageLabels(_ layout: FlowLayout?) {
        guard let layout else { return }
        var next = labels
        for card in layout.cards where card.kind == .stage {
            for (id, label) in StepLabels.adoptions(members: card.stepIDs, labels: next) { next[id] = label }
        }
        commit(next)
    }

    // MARK: Layout

    private func relayout() {
        let next = detail.map { FlowLayout(detail: $0) }
        if next != layout {
            layout = next
            adoptStageLabels(next)
        }
        if let proposal, let projectID = proposalProjectID, shown.details[projectID] != nil {
            var shaped: ProjectDetail? = shown.details[projectID]
            Self.lay(add: proposal.add, remove: proposal.remove, order: proposal.order, newSteps: proposal.newSteps, standIn: -1_000_000, onto: &shaped)
            guard let preview = shaped else { return }
            if preview != previewDetail { previewDetail = preview }
            // The links the proposal takes away are drawn faded where they still run left to right.
            let laid = FlowLayout(detail: preview, ghosts: proposal.remove)
            if laid != previewLayout { previewLayout = laid }
        } else {
            if previewDetail != nil { previewDetail = nil }
            if previewLayout != nil { previewLayout = nil }
        }
    }

    /// A project's steps with a proposal laid over them: links added and taken away, the order written, new steps added with
    /// stand-in ids counting down from `standIn`.
    private static func lay(add: [StepLink], remove: [StepLink], order: [Int], newSteps: [ProposedStep], standIn: Int,
                            onto detail: inout ProjectDetail?) {
        guard var shaped = detail else { return }
        let removed = Set(remove)
        for index in shaped.steps.indices {
            let id = shaped.steps[index].id
            shaped.steps[index].after.removeAll { removed.contains(StepLink(task: id, after: $0)) }
            for link in add where link.task == id && !shaped.steps[index].after.contains(link.after) {
                shaped.steps[index].after.append(link.after)
            }
            if let place = order.firstIndex(of: id) { shaped.steps[index].sortOrder = place }
        }
        let next = (shaped.steps.map(\.sortOrder).max() ?? -1) + 1
        for (offset, step) in newSteps.enumerated() {
            shaped.steps.append(ProjectStep(id: standIn - offset, title: step.title, sortOrder: next + offset, after: step.after,
                                            projectID: shaped.project.id))
        }
        detail = shaped
    }

    /// Indexes of proposed steps in an order that puts each after the ones it waits on. Links that loop or point nowhere are
    /// ignored for the order.
    static func dependencyOrder(_ steps: [ProposedStep]) -> [Int] {
        var placed: [Int] = []
        var isPlaced = Set<Int>()
        var left = Array(steps.indices)
        while !left.isEmpty {
            let ready = left.filter { index in
                steps[index].after.allSatisfy { $0 == index || !steps.indices.contains($0) || isPlaced.contains($0) }
            }
            // A loop: take the first left so every step is still added.
            let take = ready.isEmpty ? [left[0]] : ready
            for index in take { placed.append(index); isPlaced.insert(index) }
            left.removeAll { isPlaced.contains($0) }
        }
        return placed
    }

    // MARK: Words

    /// Cuts a title so a note stays under 60 characters.
    static func short(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func reason(_ error: Error) -> String {
        (error as? MailError)?.message ?? error.localizedDescription
    }
}

// MARK: - Changing a snapshot

extension ProjectsModel.Snapshot {
    func step(_ id: Int) -> ProjectStep? {
        for detail in details.values { if let step = detail.steps.first(where: { $0.id == id }) { return step } }
        return loose.first { $0.id == id }
    }

    mutating func updateStep(_ id: Int, _ change: (inout ProjectStep) -> Void) {
        for key in details.keys {
            if let index = details[key]?.steps.firstIndex(where: { $0.id == id }) { change(&details[key]!.steps[index]) }
        }
        if let index = loose.firstIndex(where: { $0.id == id }) { change(&loose[index]) }
    }

    /// Takes a task out of wherever it is drawn.
    mutating func take(_ id: Int) -> ProjectStep? {
        var found: ProjectStep?
        for key in details.keys {
            if let index = details[key]?.steps.firstIndex(where: { $0.id == id }) { found = details[key]!.steps.remove(at: index) }
        }
        if let index = loose.firstIndex(where: { $0.id == id }) { found = loose.remove(at: index) }
        return found
    }

    /// Draws a task where its project says: in that project's steps when they are read, or among the loose tasks.
    mutating func put(_ step: ProjectStep) {
        if let projectID = step.projectID {
            details[projectID]?.steps.append(step)
        } else if step.isOpen {
            loose.append(step)
        }
    }

    mutating func updateProject(_ id: Int, _ change: (inout ProjectSummary) -> Void) {
        if let index = projects.firstIndex(where: { $0.id == id }) { change(&projects[index]) }
        if details[id] != nil { change(&details[id]!.project) }
    }
}
