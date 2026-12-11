// Tests Wave 3C Tasks/Projects performance & stability fixes: precomputed waitingOnNames parity, FlowWords/TaskDue formatting parity, FlowGeometryCache memoization, targeted reloads, bounded concurrency, and active/background polling.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore
import WoozyMailTodo
import WoozyTodoCore

/// Minimal in-memory `ProjectSource` that tracks concurrent `project(id:)` fetches and read calls.
private final class TrackingProjectSource: ProjectSource, @unchecked Sendable {
    private let lock = NSLock()
    private var projectList: [ProjectSummary]
    private var steps: [ProjectStep]
    private var externals: [Int: [ExternalStep]]
    private var currentProjectFetches = 0
    private var peakProjectFetches = 0
    private var projectFetchDelay: Duration
    private var readLog: [String] = []

    init(projects: [ProjectSummary], steps: [ProjectStep], externals: [Int: [ExternalStep]] = [:], projectFetchDelay: Duration = .zero) {
        self.projectList = projects
        self.steps = steps
        self.externals = externals
        self.projectFetchDelay = projectFetchDelay
    }

    var reads: [String] { lock.withLock { readLog } }
    var maxConcurrentFetches: Int { lock.withLock { peakProjectFetches } }
    func clearReads() { lock.withLock { readLog.removeAll() } }

    func projects(includeArchived: Bool) async throws -> [ProjectSummary] {
        lock.withLock {
            readLog.append("projects")
            return projectList.filter { includeArchived || $0.status != .archived }
        }
    }

    func project(id: Int) async throws -> ProjectDetail {
        lock.withLock {
            readLog.append("project:\(id)")
            currentProjectFetches += 1
            peakProjectFetches = max(peakProjectFetches, currentProjectFetches)
        }
        defer {
            lock.withLock { currentProjectFetches -= 1 }
        }
        if projectFetchDelay > .zero {
            try? await Task.sleep(for: projectFetchDelay)
        }
        return try lock.withLock {
            guard let summary = projectList.first(where: { $0.id == id }) else { throw MailError("Missing project \(id)") }
            let mine = steps.filter { $0.projectID == id }
            return ProjectDetail(project: summary, steps: mine, external: externals[id] ?? [])
        }
    }

    func looseTasks() async throws -> [ProjectStep] {
        lock.withLock {
            readLog.append("loose")
            return steps.filter { $0.projectID == nil && $0.isOpen }
        }
    }

    func createProject(name: String, icon: String?, color: String?, fromTask: Int?) async throws -> ProjectSummary {
        throw MailError("unused")
    }
    func updateProject(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) async throws -> String? {
        lock.withLock {
            if let index = projectList.firstIndex(where: { $0.id == id }) {
                if let name { projectList[index].name = name }
                if let status { projectList[index].status = status }
            }
            return "chg-upd-\(id)"
        }
    }
    func dissolveProject(id: Int) async throws -> String? { nil }
    func addStep(projectID: Int?, title: String, after: [Int], idea: Bool) async throws -> CreatedTask {
        lock.withLock {
            let id = (steps.map(\.id).max() ?? 100) + 1
            steps.append(ProjectStep(id: id, title: title, sortOrder: id, after: after, isIdea: idea, projectID: projectID))
            return CreatedTask(id: id, title: title, changeID: "chg-add-\(id)")
        }
    }
    func moveTask(id: Int, toProject projectID: Int?) async throws -> String? { nil }
    func addDependency(task: Int, after: Int) async throws -> String? { nil }
    func removeDependency(task: Int, after: Int) async throws -> String? { nil }
    func setStatus(task: Int, status: StepStatus) async throws -> String? {
        lock.withLock {
            if let index = steps.firstIndex(where: { $0.id == task }) { steps[index].status = status }
            return "chg-status-\(task)"
        }
    }
    func setIdea(task: Int, idea: Bool) async throws -> String? { nil }
    func rename(task: Int, title: String) async throws -> String? {
        lock.withLock {
            if let index = steps.firstIndex(where: { $0.id == task }) { steps[index].title = title }
            return "chg-rename-\(task)"
        }
    }
    func setDue(task: Int, day: String?) async throws -> String? { nil }
    func reorder(ids: [Int]) async throws -> String? { nil }
    func applyPlan(add: [StepLink], remove: [StepLink], order: [Int]) async throws -> String? { nil }
    func undo(changeID: String) async throws {}
}

/// Counting task list source for verifying background polling throttling and active wakeup.
private final class CountingTaskList: TaskListSource, @unchecked Sendable {
    private let lock = NSLock()
    private var readCount = 0
    var count: Int { lock.withLock { readCount } }

    func today() async throws -> TodoDay {
        lock.withLock { readCount += 1 }
        return TodoDay(tasks: [TodoItem(id: 1, title: "Check build")], asOf: nil)
    }

    func complete(id: Int) async throws -> String? { nil }
    func add(title: String) async throws -> CreatedTask { CreatedTask(id: 2, title: title) }
    func undo(changeID: String) async throws {}
}

@MainActor
@Suite(.serialized) struct TasksProjectsPerfTests {
    @Test func rowsPrecomputedWaitingOnNamesMatchWaitingOnMethodAcrossScopes() async {
        let source = TrackingProjectSource(
            projects: [
                ProjectSummary(id: 1, name: "Alpha", status: .active),
                ProjectSummary(id: 2, name: "Beta", status: .active),
            ],
            steps: [
                ProjectStep(id: 10, title: "Done step", status: .done, sortOrder: 0, projectID: 1),
                ProjectStep(id: 11, title: "Skipped step", status: .skipped, sortOrder: 1, projectID: 1),
                ProjectStep(id: 12, title: "Active step", status: .inProgress, sortOrder: 2, after: [10], projectID: 1),
                ProjectStep(id: 13, title: "Open step", status: .todo, sortOrder: 3, after: [11], projectID: 1),
                ProjectStep(id: 14, title: "Blocked by many", status: .todo, sortOrder: 4, after: [10, 12, 13, 20, 999, 40], projectID: 1),
                ProjectStep(id: 20, title: "Beta open", status: .todo, sortOrder: 0, projectID: 2),
                ProjectStep(id: 21, title: "Beta waiting on external", status: .todo, sortOrder: 1, after: [777, 778], projectID: 2),
                ProjectStep(id: 40, title: "Loose open", status: .todo, sortOrder: 0, projectID: nil),
                ProjectStep(id: 41, title: "Loose blocked", status: .todo, sortOrder: 1, after: [40, 10], projectID: nil),
            ],
            externals: [
                2: [
                    ExternalStep(id: 777, title: "Archived blocker", status: .todo, projectName: "Old"),
                    ExternalStep(id: 778, title: "Finished external", status: .done, projectName: "Old"),
                ],
            ]
        )
        let model = ProjectsModel(source: source)
        await model.refresh()

        for scope in [ProjectsModel.TableScope.all, .loose, .project(1), .project(2)] {
            let rows = model.rows(scope: scope)
            for row in rows {
                #expect(row.waitingOnNames == model.waitingOn(row.step))
            }
        }

        let allByID = Dictionary(uniqueKeysWithValues: model.rows(scope: .all).map { ($0.id, $0) })
        #expect(allByID[14]?.waitingOnNames == ["Active step", "Open step", "Beta open", "Loose open"])
        #expect(allByID[14]?.standing == .waiting)
        #expect(allByID[21]?.waitingOnNames == ["Archived blocker"])
        #expect(allByID[21]?.standing == .waiting)
        #expect(allByID[41]?.waitingOnNames == ["Loose open"])
        #expect(allByID[13]?.waitingOnNames == [])
        #expect(allByID[13]?.standing == .canStart)
        #expect(allByID[11] == nil, "skipped tasks remain excluded from rows")

        // Verify tableSections and boardColumns carry the precomputed names through.
        let waitingColumn = model.boardColumns.first { $0.standing == .waiting }
        let boardRow14 = waitingColumn?.rows.first { $0.id == 14 }
        #expect(boardRow14?.waitingOnNames == ["Active step", "Open step", "Beta open", "Loose open"])
    }

    @Test func flowWordsDisplayMatchesLegacyRegexAcrossEdgeCases() {
        let samples = [
            "",
            "Plain title with no hyphen",
            "Buy USB-C cables",
            "3-D print bracket",
            "Plan it - then go",
            "a-b-c-d",
            "-leading and trailing-",
            "café-bar & naïve-test",
            "🚀 USB-C 2-way adapter",
            "double--hyphen",
        ]
        for text in samples {
            let legacy = text.replacingOccurrences(of: #"(?<=[\p{L}\p{N}])-(?=[\p{L}\p{N}])"#, with: "\u{2011}", options: .regularExpression)
            #expect(FlowWords.display(text) == legacy)
        }
    }

    @Test func flowWordsDueAndTaskDueWordsMatchFreshDateFormattersAcrossTimeZones() {
        let previous = LocalTime.pinned
        defer { LocalTime.pinned = previous }

        let zones = ["Australia/Sydney", "UTC", "America/New_York"].compactMap(TimeZone.init(identifier:))
        let days: [String?] = [nil, "", "not-a-date", "2026-01-01", "2026-02-28", "2026-07-31", "2026-12-09"]

        for zone in zones {
            LocalTime.pinned = zone
            let flowExpected = DateFormatter()
            flowExpected.calendar = LocalTime.calendar
            flowExpected.timeZone = LocalTime.timeZone
            flowExpected.locale = Locale(identifier: "en_AU")
            flowExpected.dateFormat = "d MMM"

            let tableExpected = DateFormatter()
            tableExpected.calendar = LocalTime.calendar
            tableExpected.timeZone = LocalTime.timeZone
            tableExpected.locale = Locale(identifier: "en_AU")
            tableExpected.dateFormat = "EEE d MMM"

            for day in days {
                let expectedFlow = day.flatMap(LocalTime.date(fromDay:)).map(flowExpected.string(from:))
                let expectedTable = day.flatMap(LocalTime.date(fromDay:)).map(tableExpected.string(from:))
                #expect(FlowWords.due(day) == expectedFlow)
                #expect(TaskDue.words(day) == expectedTable)
            }
        }
    }

    @Test func flowGeometryCacheReusesLayoutAndInvalidatesOnKeyChange() {
        let layout = FlowLayout(steps: [
            ProjectStep(id: 1, title: "Step one", sortOrder: 0),
            ProjectStep(id: 2, title: "Step two", sortOrder: 1, after: [1]),
        ])
        let cache = FlowGeometryCache(capacity: 4)
        let keyA = FlowGeometryCache.Key(availableWidth: 900, axis: .horizontal, editingLabelCardID: nil,
                                         face: .system, openStages: [], labels: [:], layout: layout)
        let build: (FlowGeometryCache.Key) -> FlowGeometry = { key in
            FlowGeometry(layout: key.layout, availableWidth: key.availableWidth, axis: key.axis,
                         metrics: FlowSizes.metrics(key.face), openStages: key.openStages) { card, w in
                FlowMeasure.height(card, in: key.layout, width: w, face: key.face, label: nil,
                                   editing: key.editingLabelCardID == card.id)
            }
        }

        let first = cache.geometry(for: keyA) { build(keyA) }
        let second = cache.geometry(for: keyA) { build(keyA) }
        #expect(first == second)
        #expect(cache.computeCount == 1)

        var keyB = keyA
        keyB.axis = .vertical
        _ = cache.geometry(for: keyB) { build(keyB) }
        #expect(cache.computeCount == 2)

        // Switching back to keyA hits LRU cache without recomputing.
        let cachedA = cache.geometry(for: keyA) { build(keyA) }
        #expect(cachedA == first)
        #expect(cache.computeCount == 2)
    }

    @Test func genericRefreshBoundsConcurrencyAndSingleProjectWriteReloadsOnlyAffectedProject() async {
        let projects = (1...10).map { ProjectSummary(id: $0, name: "P\($0)", status: .active) }
        let steps = (1...10).map { ProjectStep(id: $0 * 10, title: "Step \($0)", sortOrder: 0, projectID: $0) }
        let source = TrackingProjectSource(projects: projects, steps: steps, projectFetchDelay: .milliseconds(15))
        let model = ProjectsModel(source: source)

        await model.refresh()
        #expect(source.maxConcurrentFetches <= 4)
        #expect(model.projects.count == 10)

        source.clearReads()
        await model.rename(task: 20, to: "Renamed step 2").value
        #expect(source.reads == ["project:2"])
        #expect(model.step(20)?.title == "Renamed step 2")
    }

    @Test func databaseProjectsRefreshSkipsUnchangedFingerprintAndFlushesDebouncedExport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("perf-db-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = DatabaseProjects(database: root.appendingPathComponent("woozy.db"), home: root, mayCreate: true,
                                  exportDebounce: .seconds(30))
        try await db.start()
        let model = ProjectsModel(source: db)
        await model.refresh()
        #expect(model.status == .ready)
        #expect(model.hasDatabaseExport)

        // Second refresh with unchanged fingerprint stays ready cleanly.
        await model.refresh()
        #expect(model.status == .ready)

        // Mutate via ProjectsModel, remove export file to prove flush writes it immediately despite 30s debounce.
        await model.createProject(name: "Flush test", icon: nil, color: nil).value
        try? FileManager.default.removeItem(at: db.exportFile)
        #expect(!FileManager.default.fileExists(atPath: db.exportFile.path))
        await model.flushDatabaseExport()
        #expect(FileManager.default.fileExists(atPath: db.exportFile.path))
    }

    @Test func pollingSlowsWhenInactiveAndWakesImmediatelyOnBecomeActive() async {
        let list = CountingTaskList()
        let tasks = TasksModel(source: list)
        let watch = Task { await tasks.run(every: .milliseconds(25), backgroundInterval: .seconds(60)) }
        defer { watch.cancel() }

        // Wait for initial active poll.
        for _ in 0..<100 where list.count == 0 {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(list.count >= 1)

        // Move to background: polling should stop firing at the fast interval.
        tasks.setAppActive(false)
        try? await Task.sleep(for: .milliseconds(15))
        let countWhenInactive = list.count
        try? await Task.sleep(for: .milliseconds(90))
        #expect(list.count == countWhenInactive, "no fast polls while inactive")

        // Returning active should wake immediately and poll well before 60s.
        tasks.setAppActive(true)
        for _ in 0..<100 where list.count == countWhenInactive {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(list.count > countWhenInactive)
    }
}
