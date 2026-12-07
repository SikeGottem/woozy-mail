// Tests the Tasks screen's model: writes drawn at once and confirmed or rolled back, Undo, the AI preview before Apply, and the table's filters and sorts.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

/// Woozy Todo's projects in memory. Every write is logged, can be refused, and keeps what it changed so undo-change restores it.
private final class FakeProjects: ProjectSource, @unchecked Sendable {
    private let lock = NSLock()
    private var projectList: [ProjectSummary] = [
        ProjectSummary(id: 1, name: "Robot arm", icon: "gearshape", color: "#4A7", status: .active),
        ProjectSummary(id: 2, name: "Fernhill rebrand", icon: "paintbrush", color: "#C84", status: .active),
        ProjectSummary(id: 3, name: "TPX2041", status: .onHold),
    ]
    private var tasks: [ProjectStep] = [
        ProjectStep(id: 10, title: "Pick the servos", status: .done, sortOrder: 0, projectID: 1),
        ProjectStep(id: 11, title: "Order parts", status: .done, sortOrder: 1, after: [10], projectID: 1),
        ProjectStep(id: 12, title: "Wire the servo driver", status: .inProgress, priority: "high", sortOrder: 2, after: [11], projectID: 1),
        ProjectStep(id: 13, title: "Calibrate each servo", sortOrder: 3, after: [12], projectID: 1),
        ProjectStep(id: 14, title: "Write the kinematics", priority: "low", dueDate: "2026-12-09", sortOrder: 4, after: [10], projectID: 1),
        ProjectStep(id: 15, title: "Pick up a cup", sortOrder: 5, after: [13, 14], projectID: 1),
        ProjectStep(id: 16, title: "Mount a camera", sortOrder: 6, isIdea: true, projectID: 1),
        ProjectStep(id: 20, title: "Signage proof", priority: "urgent", dueDate: "2026-12-03", sortOrder: 0, projectID: 2),
        ProjectStep(id: 30, title: "Site analysis", sortOrder: 0, projectID: 3),
        ProjectStep(id: 40, title: "Pick up dry cleaning", dueDate: "2026-12-02", sortOrder: 0),
        ProjectStep(id: 41, title: "Renew the library card", sortOrder: 1),
    ]
    private var saved: [String: ([ProjectSummary], [ProjectStep])] = [:]
    private var calls: [String] = []
    private var nextID = 100
    private var changeCount = 0
    /// Refuses the write whose log line starts with this.
    var refuse: (prefix: String, reason: String)?

    var log: [String] { lock.withLock { calls } }
    var writes: [String] { log.filter { !$0.hasPrefix("read") } }
    func task(_ id: Int) -> ProjectStep? { lock.withLock { tasks.first { $0.id == id } } }
    func summary(_ id: Int) -> ProjectSummary? { lock.withLock { projectList.first { $0.id == id } } }

    private func write(_ line: String, _ change: () throws -> Void) throws -> String {
        try lock.withLock {
            calls.append(line)
            if let refuse, line.hasPrefix(refuse.prefix) { throw MailError(refuse.reason) }
            changeCount += 1
            let id = "change-\(changeCount)"
            saved[id] = (projectList, tasks)
            try change()
            return id
        }
    }

    private func summarise(_ p: ProjectSummary) -> ProjectSummary {
        var p = p
        let mine = tasks.filter { $0.projectID == p.id }
        p.openCount = mine.filter(\.isOpen).count
        p.doneCount = mine.filter { $0.status == .done }.count
        p.nowTitle = mine.first { $0.status == .inProgress }?.title
        return p
    }

    func projects(includeArchived: Bool) async throws -> [ProjectSummary] {
        lock.withLock {
            calls.append("read projects")
            return projectList.filter { includeArchived || $0.status != .archived }.map(summarise)
        }
    }

    func project(id: Int) async throws -> ProjectDetail {
        try lock.withLock {
            guard let p = projectList.first(where: { $0.id == id }) else { throw MailError("No project \(id).") }
            let steps = tasks.filter { $0.projectID == id }
            let inside = Set(steps.map(\.id))
            let outside = Set(steps.flatMap(\.after)).subtracting(inside).sorted()
            let external = outside.compactMap { oid in
                tasks.first { $0.id == oid }.map { t in
                    ExternalStep(id: t.id, title: t.title, status: t.status, projectName: projectList.first { $0.id == t.projectID }?.name)
                }
            }
            return ProjectDetail(project: summarise(p), steps: steps, external: external)
        }
    }

    func looseTasks() async throws -> [ProjectStep] {
        lock.withLock { tasks.filter { $0.projectID == nil && $0.isOpen } }
    }

    func createProject(name: String, icon: String?, color: String?, fromTask: Int?) async throws -> ProjectSummary {
        var made: ProjectSummary?
        _ = try write("create \(name)\(fromTask.map { " from \($0)" } ?? "")") {
            if projectList.contains(where: { $0.name == name }) { throw MailError("There is already a project called \(name).") }
            nextID += 1
            let p = ProjectSummary(id: nextID, name: name, icon: icon, color: color)
            projectList.append(p)
            if let fromTask, let i = tasks.firstIndex(where: { $0.id == fromTask }) { tasks[i].projectID = p.id }
            made = p
        }
        return made!
    }

    func updateProject(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) async throws -> String? {
        try write("update-project \(id)\(status.map { " \($0.rawValue)" } ?? "")\(name.map { " \($0)" } ?? "")") {
            guard let i = projectList.firstIndex(where: { $0.id == id }) else { throw MailError("No project \(id).") }
            if let name { projectList[i].name = name }
            if let icon { projectList[i].icon = icon }
            if let color { projectList[i].color = color }
            if let status { projectList[i].status = status }
        }
    }

    func dissolveProject(id: Int) async throws -> String? {
        try write("dissolve \(id)") {
            for i in tasks.indices where tasks[i].projectID == id && tasks[i].isOpen { tasks[i].projectID = nil; tasks[i].isIdea = false }
            if let i = projectList.firstIndex(where: { $0.id == id }) { projectList[i].status = .archived }
        }
    }

    func addStep(projectID: Int?, title: String, after: [Int], idea: Bool) async throws -> CreatedTask {
        var id = 0
        let change = try write("add \(title) after \(after)\(idea ? " idea" : "")") {
            nextID += 1
            id = nextID
            tasks.append(ProjectStep(id: id, title: title, sortOrder: 50 + id, after: after, isIdea: idea, projectID: projectID))
        }
        return CreatedTask(id: id, title: title, changeID: change)
    }

    func moveTask(id: Int, toProject projectID: Int?) async throws -> String? {
        try write("move \(id) to \(projectID.map(String.init) ?? "none")") {
            if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].projectID = projectID }
        }
    }

    func addDependency(task: Int, after: Int) async throws -> String? {
        try write("link \(task) after \(after)") {
            if let i = tasks.firstIndex(where: { $0.id == task }), !tasks[i].after.contains(after) { tasks[i].after.append(after) }
        }
    }

    func removeDependency(task: Int, after: Int) async throws -> String? {
        try write("unlink \(task) after \(after)") {
            if let i = tasks.firstIndex(where: { $0.id == task }) { tasks[i].after.removeAll { $0 == after } }
        }
    }

    func setStatus(task: Int, status: StepStatus) async throws -> String? {
        try write("status \(task) \(status.rawValue)") {
            guard let i = tasks.firstIndex(where: { $0.id == task }) else { return }
            // As the engine: update-task only changes an open task.
            if tasks[i].status == .done && status != .done { throw MailError("Task #\(task) is done, not open.") }
            tasks[i].status = status
        }
    }

    func setIdea(task: Int, idea: Bool) async throws -> String? {
        try write("idea \(task) \(idea)") {
            if let i = tasks.firstIndex(where: { $0.id == task }) { tasks[i].isIdea = idea }
        }
    }

    func rename(task: Int, title: String) async throws -> String? {
        try write("rename \(task) \(title)") {
            if let i = tasks.firstIndex(where: { $0.id == task }) { tasks[i].title = title }
        }
    }

    func setDue(task: Int, day: String?) async throws -> String? {
        try write("due \(task) \(day ?? "none")") {
            if let i = tasks.firstIndex(where: { $0.id == task }) { tasks[i].dueDate = day; if day == nil { tasks[i].dueTime = nil } }
        }
    }

    func reorder(ids: [Int]) async throws -> String? {
        try write("reorder \(ids)") {
            for (n, id) in ids.enumerated() { if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].sortOrder = n } }
        }
    }

    func applyPlan(add: [StepLink], remove: [StepLink], order: [Int]) async throws -> String? {
        let adds = add.map { "\($0.task)>\($0.after)" }, removes = remove.map { "\($0.task)>\($0.after)" }
        return try write("plan +\(adds) -\(removes) \(order)") {
            for link in add { if let i = tasks.firstIndex(where: { $0.id == link.task }) { tasks[i].after.append(link.after) } }
            for link in remove { if let i = tasks.firstIndex(where: { $0.id == link.task }) { tasks[i].after.removeAll { $0 == link.after } } }
            for (n, id) in order.enumerated() { if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].sortOrder = n } }
        }
    }

    func undo(changeID: String) async throws {
        lock.withLock {
            calls.append("undo \(changeID)")
            if let (p, t) = saved[changeID] { projectList = p; tasks = t }
        }
    }
}

/// The on-device model, answering with whatever the test sets.
private final class FakePlanner: ProjectPlanning, @unchecked Sendable {
    var isAvailable = true
    var order = PlanProposal()
    var steps: [ProposedStep] = []
    var failure: String?
    private(set) var asked: [String] = []

    func proposeOrder(project: ProjectDetail) async throws -> PlanProposal {
        asked.append("order \(project.project.id)")
        if let failure { throw MailError(failure) }
        return order
    }

    func proposeSteps(name: String, goal: String) async throws -> [ProposedStep] {
        asked.append("steps \(name)")
        if let failure { throw MailError(failure) }
        return steps
    }
}

@MainActor
private final class Notes {
    var all: [(text: String, action: String?, run: (() -> Void)?)] = []
    var texts: [String] { all.map(\.text) }
    var last: (text: String, action: String?, run: (() -> Void)?)? { all.last }
}

@MainActor
@Suite struct ProjectsModelTests {
    private func make(_ source: FakeProjects = FakeProjects(), planner: FakePlanner? = FakePlanner()) async -> (ProjectsModel, Notes) {
        let model = ProjectsModel(source: source, planner: planner)
        let notes = Notes()
        model.toast = { text, action, _, run in notes.all.append((text, action, run)) }
        await model.refresh()
        return (model, notes)
    }

    // MARK: Reading

    @Test func readsProjectsTheirTreesAndLooseTasks() async {
        let (model, _) = await make()
        #expect(model.status == .ready)
        #expect(model.visibleProjects.map(\.name) == ["Robot arm", "Fernhill rebrand"])
        #expect(model.count(.onHold) == 1)
        #expect(model.selectedProjectID == 1, "the first active project opens")
        #expect(model.detail?.steps.count == 7)
        #expect(model.loose.map(\.id) == [40, 41])
        #expect(model.layout?.goalID == 15)
        #expect(model.ideas.map(\.id) == [16])
        #expect(model.isOn && model.canPlan)
    }

    @Test func choosingOnHoldShowsThoseProjects() async {
        let (model, _) = await make()
        model.setFilter(.onHold)
        #expect(model.visibleProjects.map(\.name) == ["TPX2041"])
        #expect(model.selectedProjectID == 3)
        await model.select(1).value
        model.openStep(13)
        #expect(model.openStep?.title == "Calibrate each servo")
        await model.select(2).value
        #expect(model.openStepID == nil, "the card closes with the project")
    }

    @Test func standingsAndUnlocks() async {
        let (model, _) = await make()
        let steps = Dictionary(uniqueKeysWithValues: (model.detail?.steps ?? []).map { ($0.id, $0) })
        #expect(model.standing(steps[12]!) == .doingNow)
        #expect(model.standing(steps[13]!) == .waiting)
        #expect(model.standing(steps[14]!) == .canStart)
        #expect(model.standing(steps[11]!) == .done)
        #expect(model.unlocks(13).map(\.id) == [15])
        #expect(model.waitingOn(steps[15]!) == ["Calibrate each servo", "Write the kinematics"])
    }

    // MARK: Writes drawn at once

    @Test func anAddedStepShowsAtOnceThenTakesItsRealID() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        let write = model.addAfter(13, title: "Tune the PID loop")
        let stand = model.detail?.steps.first { $0.title == "Tune the PID loop" }
        #expect(stand != nil && stand!.id < 0, "drawn before the engine answers")
        #expect(stand?.after == [13])
        #expect(source.writes.isEmpty)
        await write.value
        #expect(source.writes == ["add Tune the PID loop after [13]"])
        #expect(model.detail?.steps.first { $0.title == "Tune the PID loop" }.map { $0.id > 0 } == true)
        #expect(notes.last?.text == "Added: Tune the PID loop")
        #expect(notes.last?.action == "Undo")
    }

    @Test func addBesideWaitsOnWhatTheStepWaitsOn() async {
        let source = FakeProjects()
        let (model, _) = await make(source)
        await model.addBeside(15, title: "Film the demo").value
        #expect(source.writes == ["add Film the demo after [13, 14]"])
    }

    @Test func aMoveShowsAtOnceAndOffersUndo() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        model.beginDrag(.loose(40))
        let write = model.drop(onProject: 1)
        #expect(model.dragging == nil)
        #expect(!model.loose.contains { $0.id == 40 }, "gone from the loose list at once")
        #expect(model.detail?.steps.contains { $0.id == 40 } == true)
        #expect(model.project(1)?.openCount == 6)
        await write.value
        #expect(source.writes == ["move 40 to 1"])
        #expect(notes.last?.text == "Moved to Robot arm")
        notes.last?.run?()
        #expect(await waitFor { model.loose.contains { $0.id == 40 } })
        #expect(source.writes.last == "undo change-1")
        #expect(source.task(40)?.projectID == nil)
    }

    @Test func removeFromProjectPutsItBackInTheList() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        await model.removeFromProject(14).value
        #expect(model.loose.contains { $0.id == 14 })
        #expect(notes.last?.text == "Removed from Robot arm")
    }

    @Test func aWholeProjectsStatusChangesAtOnce() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        let write = model.setStatus(project: 1, .onHold)
        #expect(model.visibleProjects.map(\.name) == ["Fernhill rebrand"], "leaves Active at once")
        await write.value
        #expect(source.writes == ["update-project 1 on_hold"])
        #expect(source.summary(1)?.status == .onHold)
        #expect(source.task(13)?.status == .todo, "its tasks are not touched")
        #expect(notes.last?.text == "Robot arm on hold")
        #expect(notes.last?.action == "Undo")
    }

    @Test func notAProjectSendsItsStepsBackToTheList() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        let write = model.notAProject(1)
        #expect(!model.projects.contains { $0.id == 1 })
        #expect(model.loose.contains { $0.id == 13 })
        #expect(!model.loose.contains { $0.id == 10 }, "done steps do not come back as loose")
        await write.value
        #expect(source.writes == ["dissolve 1"])
        #expect(notes.last?.text == "Not a project: Robot arm")
        #expect(model.selectedProjectID == 2, "the next project opens")
    }

    @Test func aLooseTaskBecomesAProject() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        let write = model.makeProject(fromTask: 41)
        #expect(model.selectedProject?.name == "Renew the library card")
        #expect(!model.loose.contains { $0.id == 41 })
        await write.value
        #expect(source.writes == ["create Renew the library card from 41"])
        #expect(model.selectedProjectID == 101)
        #expect(model.detail?.steps.map(\.id) == [41])
        #expect(notes.last?.text == "Renew the library card is a project")
    }

    @Test func aDueDateIsWrittenWithUndoAndARefusalPutsTheOldDateBackInTheEnginesWords() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        await model.setDue(task: 13, day: "2026-12-12").value
        #expect(source.writes == ["due 13 2026-12-12"])
        #expect(model.step(13)?.dueDate == "2026-12-12")
        #expect(notes.last?.action == "Undo")
        notes.last?.run?()
        #expect(await waitFor { model.step(13)?.dueDate == nil })
        #expect(source.writes.last == "undo change-1")
        await model.setDue(task: 14, day: nil).value
        #expect(source.writes.last == "due 14 none")
        #expect(model.step(14)?.dueDate == nil)
        source.refuse = (prefix: "due 14", reason: "A repeating task needs a due date.")
        let before = notes.all.count
        await model.setDue(task: 14, day: "2026-12-20").value
        #expect(model.step(14)?.dueDate == nil)
        #expect(notes.all.count == before + 1 && notes.last?.text == "Couldn't change the date. A repeating task needs a due date.")
    }

    @Test func renameAndLook() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        let write = model.renameProject(1, to: "Robot arm v2")
        #expect(model.selectedProject?.name == "Robot arm v2")
        await write.value
        #expect(notes.last?.text == "Renamed to Robot arm v2")
        await model.setLook(project: 1, icon: "cpu", color: "#123456").value
        #expect(model.project(1)?.icon == "cpu")
        await model.rename(task: 13, to: "Calibrate the servos").value
        #expect(model.step(13)?.title == "Calibrate the servos")
        await model.reorder([14, 13]).value
        #expect(source.writes.last == "reorder [14, 13]")
    }

    @Test func doneOnlyFromItsOwnActionAndTheCountsFollow() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        let write = model.setStatus(task: 12, .done)
        #expect(model.step(12)?.status == .done)
        #expect(model.project(1)?.doneCount == 3)
        await write.value
        #expect(source.writes == ["status 12 done"])
        #expect(notes.last?.text == "Done: Wire the servo driver")
        #expect(model.standing(model.step(13)!) == .canStart)
    }

    @Test func startIsOneClickToDoingNowAndUndoable() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        #expect(model.standing(model.step(14)!) == .canStart)
        let write = model.start(14)
        #expect(model.step(14)?.status == .inProgress, "drawn at once")
        await write.value
        #expect(source.writes == ["status 14 in_progress"])
        #expect(notes.last?.text.hasPrefix("Doing now: ") == true)
        #expect(notes.last?.action != nil, "the note offers Undo")
        // Pause puts it back to not started.
        await model.setStatus(task: 14, .todo).value
        #expect(model.step(14)?.status == .todo)
    }

    @Test func aFocusRingNeedsKeyboardNavigationNotJustAFocusedContainer() {
        // A container that has focus makes everything inside it read as focused; without keyboard navigation no button can
        // hold focus itself, so none of them draws a ring.
        #expect(!FocusRing.draws(focused: true, keyboardNavigation: false))
        #expect(FocusRing.draws(focused: true, keyboardNavigation: true))
        #expect(!FocusRing.draws(focused: false, keyboardNavigation: true))
    }

    /// The Arm build sample a little way in: the test piece done, the follower arm parts in progress.
    static let armUnderWay: [ProjectStep] = [
        ProjectStep(id: 450, title: "Print the Lego test piece to check printer sizing", status: .done, sortOrder: 0),
        ProjectStep(id: 451, title: "Print the follower arm parts", status: .inProgress, sortOrder: 1, after: [450]),
        ProjectStep(id: 452, title: "Order 6 follower servos (12V 30 kg ST3215)", sortOrder: 2),
        ProjectStep(id: 453, title: "Order 2 servo control boards", sortOrder: 3),
        ProjectStep(id: 454, title: "Buy power supplies, USB-C cables, clamps and screwdrivers", sortOrder: 4, after: [453]),
        ProjectStep(id: 455, title: "Set the follower servo IDs and centre them", sortOrder: 5, after: [452, 453, 454]),
        ProjectStep(id: 456, title: "Assemble the follower arm", sortOrder: 6, after: [451, 455]),
        ProjectStep(id: 457, title: "Install LeRobot and calibrate the follower", sortOrder: 7, after: [456]),
        ProjectStep(id: 458, title: "Order 6 leader servos from Feetech (1 / 2 / 3 gear split)", sortOrder: 8),
        ProjectStep(id: 459, title: "Print the leader arm parts", sortOrder: 9, after: [450]),
        ProjectStep(id: 460, title: "Set the leader servo IDs and centre them", sortOrder: 10, after: [453, 454, 458]),
        ProjectStep(id: 461, title: "Assemble the leader arm", sortOrder: 11, after: [459, 460]),
        ProjectStep(id: 462, title: "Teleoperate: follower copies the leader", sortOrder: 12, after: [457, 461]),
        ProjectStep(id: 463, title: "Get a webcam for recording demos", sortOrder: 13),
        ProjectStep(id: 464, title: "Record demos of one simple task", sortOrder: 14, after: [462, 463]),
        ProjectStep(id: 465, title: "Train a policy and let the arm do the task itself", sortOrder: 15, after: [464]),
    ]

    @Test(arguments: [1000.0, 1180.0, 1500.0])
    func aStepsCardNeverCoversTheStepInProgressAndStaysOnTheSheet(width: Double) {
        let layout = FlowLayout(steps: Self.armUnderWay)
        let geometry = FlowGeometry(layout: layout, availableWidth: width, metrics: FlowSizes.metrics(.system)) { card, w in
            FlowMeasure.height(card, in: layout, width: w, face: .system)
        }
        let doing = geometry.frame(layout.node(451)!.cardID)!
        let size = CGSize(width: ProjectStepCard.width, height: 300)
        let bottom = max(860, geometry.size.height + FlowSizes.bottomRoom)
        let bounds = CGRect(x: Space.s, y: 0, width: geometry.size.width - Space.s * 2, height: bottom)
        for node in layout.nodes where node.id != 451 {
            let target = geometry.frame(node.cardID)!
            let origin = FlowGeometry.popoverOrigin(beside: target, size: size, bounds: bounds, bottom: bottom, keepClear: [doing],
                                                    others: geometry.frames.values.filter { $0 != target })
            let rect = CGRect(origin: origin, size: size)
            #expect(!rect.intersects(doing), "the card for \(node.id) covers the step in progress")
            #expect(!rect.intersects(target), "the card for \(node.id) covers its own step")
            #expect(rect.maxY <= bottom && rect.minX >= 0 && rect.maxX <= geometry.size.width)
        }
    }

    @Test func aCardIsAsTallAsItsWordsAndItsPortsSitOnItsFirstLine() {
        let layout = FlowLayout(steps: [
            ProjectStep(id: 1, title: "Order boards", sortOrder: 0),
            ProjectStep(id: 2, title: "Buy power supplies, USB-C cables, clamps and screwdrivers", sortOrder: 1),
            ProjectStep(id: 3, title: "Print parts", status: .inProgress, sortOrder: 2),
        ])
        let short = layout.card(of: 1)!, long = layout.card(of: 2)!, doing = layout.card(of: 3)!
        let one = FlowMeasure.height(short, in: layout, width: 240, face: .system)
        #expect(FlowMeasure.height(long, in: layout, width: 240, face: .system) > one, "a long title takes a second line")
        #expect(FlowMeasure.height(doing, in: layout, width: 240, face: .system) > one, "Doing now sits under the title")
        #expect(FlowSizes.metrics(.system).portOffset == FlowSizes.inset + FlowSizes.line(.body, .system) / 2)
    }

    @Test func theFlowOpensOnTheStepInProgressOrTheFirstThatCanStart() {
        #expect(ProjectTreeView.focusCard(FlowLayout(steps: Self.armUnderWay)) == "step-451")
        let fresh = Self.armUnderWay.map { var s = $0; s.status = .todo; return s }
        #expect(ProjectTreeView.focusCard(FlowLayout(steps: fresh)) == "step-450")
    }

    @Test func aHyphenInsideAWordNeverBreaks() {
        #expect(FlowWords.display("Buy USB-C cables") == "Buy USB\u{2011}C cables")
        #expect(FlowWords.display("Plan it - then go") == "Plan it - then go", "a dash between words still breaks")
    }

    @Test func thePulseFadesAsItGrowsAndTheCardEdgeFadesByMidBeat() {
        #expect(Pulse.ringOpacity(0) > Pulse.ringOpacity(0.5) && Pulse.ringOpacity(1) == 0)
        #expect(Pulse.edgeOpacity(0) > 0 && Pulse.edgeOpacity(0.5) == 0)
    }

    @Test func theFlowsDirectionIsKeptPerProjectAndTheLastChoiceIsTheDefault() async {
        let suite = "woozy-mail-tests-direction-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let (model, _) = await make()
        model.useDefaults(defaults)
        #expect(model.direction == .horizontal, "nothing kept: left to right")
        await model.select(1).value
        model.setDirection(.vertical)
        #expect(model.direction == .vertical && model.direction(for: 1) == .vertical)
        await model.select(2).value
        #expect(model.direction == .vertical, "a project never set takes the last choice")
        model.setDirection(.horizontal)
        #expect(model.direction(for: 1) == .vertical, "each project keeps its own")
        // Read back by a new model from the same defaults.
        let (again, _) = await make()
        again.useDefaults(defaults)
        #expect(again.direction(for: 1) == .vertical && again.direction(for: 2) == .horizontal)
        #expect(again.direction(for: 99) == .horizontal, "the default is the last choice made")
        // Without defaults (the demo, pictures) nothing is kept.
        let (bare, _) = await make()
        bare.setDirection(.vertical)
        #expect(ProjectsModel(source: FakeProjects()).direction == .horizontal)
    }

    @Test func theFlowOpensScrolledToShowItsFocusWhicheverWayItRuns() {
        let layout = FlowLayout(steps: Self.armUnderWay.map { var s = $0; if s.id == 451 { s.status = .done }; if s.id == 462 { s.status = .inProgress }; return s })
        for axis in FlowAxis.allCases {
            let geometry = FlowGeometry(layout: layout, availableWidth: 1000, axis: axis, metrics: FlowSizes.metrics(.system)) { card, w in
                FlowMeasure.height(card, in: layout, width: w, face: .system)
            }
            let viewport = CGSize(width: 1000, height: 700)
            let focus = geometry.frame(ProjectTreeView.focusCard(layout)!)!
            let to = ProjectTreeView.openOffset(focus, geometry: geometry, viewport: viewport)
            let seen = CGRect(origin: to, size: viewport)
            #expect(seen.contains(focus), "\(axis): the step in progress is in view")
        }
        #expect(ProjectTreeView.openOffset(nil, geometry: FlowGeometry(layout: layout, availableWidth: 1000) { _, _ in 60 },
                                           viewport: CGSize(width: 1000, height: 700)) == .zero)
    }

    @Test func boardDropsSetStatus() async {
        let source = FakeProjects()
        let (model, _) = await make(source)
        await model.drop(task: 14, on: .doingNow).value
        await model.drop(task: 13, on: .waiting).value
        await model.drop(task: 12, on: .canStart).value
        await model.drop(task: 20, on: .done).value
        #expect(source.writes == ["status 14 in_progress", "status 12 todo", "status 20 done"])
    }

    @Test func anIdeaDroppedOnAStepGoesOnTheTreeAfterIt() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        model.beginDrag(.idea(16))
        let write = model.drop(onStep: 13)
        #expect(model.step(16)?.isIdea == false)
        #expect(model.step(16)?.after == [13])
        #expect(model.ideas.isEmpty)
        await write.value
        #expect(source.writes == ["idea 16 false", "link 16 after 13"])
        #expect(notes.last?.text == "Put after Calibrate each servo")
        notes.last?.run?()
        #expect(await waitFor { source.writes.count == 4 })
        #expect(source.writes.suffix(2) == ["undo change-2", "undo change-1"], "newest first")
        #expect(source.task(16)?.isIdea == true)
    }

    // MARK: Moving steps between branches, and the plus

    @Test func aStepDroppedOnAnotherComesAfterItInOneUndoableChange() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        model.beginDrag(.step(13))
        model.target(.step(14), true)
        #expect(model.dropVerdict(on: .step(14))?.isAllowed == true, "the hint and the drop agree")
        let write = model.drop(onStep: 14)
        #expect(model.dragging == nil && model.dropTarget == nil)
        #expect(model.step(13)?.after == [14], "drawn at once")
        await write.value
        #expect(source.writes == [#"plan +["13>14"] -["13>12"] []"#], "one change")
        #expect(source.task(13)?.after == [14])
        #expect(notes.last?.text == "Moved after Write the kinematics")
        #expect(notes.last?.action == "Undo")
        #expect(notes.last!.text.count < 60)
        notes.last?.run?()
        #expect(await waitFor { source.task(13)?.after == [12] })
        #expect(source.writes.last == "undo change-1")
        #expect(await waitFor { model.step(13)?.after == [12] })
    }

    @Test func loopAndSelfDropsWriteNothing() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        let before = notes.all.count
        model.beginDrag(.step(12))
        #expect(model.dropVerdict(on: .step(15)) == .refused(.loop), "15 waits on 13, which waits on 12")
        await model.drop(onStep: 15).value
        model.beginDrag(.step(12))
        await model.drop(onStep: 13).value
        model.beginDrag(.step(13))
        #expect(model.dropVerdict(on: .step(13)) == .refused(.itself))
        await model.drop(onStep: 13).value
        model.beginDrag(.step(13))
        #expect(model.dropVerdict(on: .step(12)) == .refused(.unchanged))
        await model.drop(onStep: 12).value
        #expect(source.writes.isEmpty)
        #expect(notes.all.count == before, "refused calmly, no note")
        #expect(model.step(12)?.after == [11] && model.step(13)?.after == [12])
    }

    @Test func aDoneStepIsDoneAndCannotBeDragged() async {
        let source = FakeProjects()
        let (model, _) = await make(source)
        model.beginDrag(.step(11))
        #expect(model.dropVerdict(on: .step(14)) == .refused(.notOpen))
        await model.drop(onStep: 14).value
        #expect(source.writes.isEmpty)
    }

    @Test func aStepDroppedOnTheTopWaitsOnNothing() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        model.beginDrag(.step(15))
        let write = model.dropOnTop()
        #expect(model.step(15)?.after == [])
        await write.value
        #expect(source.writes == [#"plan +[] -["15>13", "15>14"] []"#])
        #expect(notes.last?.text == "Waits on nothing now")
        model.beginDrag(.step(15))
        await model.dropOnTop().value
        #expect(source.writes.count == 1, "already at the top: nothing more")
    }

    @Test func thePlusAddsAStepAfterThatStep() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        model.openStep(14)
        model.beginAddAfter(14)
        #expect(model.addingAfterID == 14)
        #expect(model.openStepID == nil, "the card makes way for the line")
        await model.addAfterFromPlus("   ").value
        #expect(source.writes.isEmpty, "empty adds nothing")
        #expect(model.addingAfterID == 14, "and the line stays open")
        let write = model.addAfterFromPlus("Tune the PID loop")
        #expect(model.addingAfterID == nil)
        #expect(model.detail?.steps.first { $0.title == "Tune the PID loop" }?.after == [14])
        await write.value
        #expect(source.writes == ["add Tune the PID loop after [14]"])
        #expect(notes.last?.text == "Added: Tune the PID loop")
    }

    @Test func thePlusLineClosesWithEscAnotherStepOrAnotherProject() async {
        let (model, _) = await make()
        model.beginAddAfter(13)
        model.cancelAddAfter()
        #expect(model.addingAfterID == nil)
        model.beginAddAfter(13)
        model.openStep(14)
        #expect(model.addingAfterID == nil)
        model.beginAddAfter(13)
        await model.select(2).value
        #expect(model.addingAfterID == nil)
    }

    // MARK: Rolled back

    @Test func aRefusedAddComesBackOutWithTheReason() async {
        let source = FakeProjects()
        source.refuse = ("add", "Woozy Todo is busy.")
        let (model, notes) = await make(source)
        let write = model.addStep("Order more servos", project: 1)
        #expect(model.detail?.steps.contains { $0.title == "Order more servos" } == true)
        await write.value
        #expect(model.detail?.steps.contains { $0.title == "Order more servos" } == false)
        #expect(notes.last?.text == "Couldn't add it. Woozy Todo is busy.")
        #expect(notes.last?.action == nil)
    }

    @Test func aLoopIsRefusedAndTheLinkComesBack() async {
        let source = FakeProjects()
        source.refuse = ("link", "That would make a loop: Pick up a cup already waits on Calibrate each servo.")
        let (model, notes) = await make(source)
        let write = model.addDependency(task: 13, after: 15)
        #expect(model.step(13)?.after == [12, 15])
        await write.value
        #expect(model.step(13)?.after == [12])
        #expect(notes.last?.text.hasPrefix("Couldn't link them. That would make a loop") == true)
    }

    @Test func aRefusedMoveGoesBack() async {
        let source = FakeProjects()
        source.refuse = ("move", "No such project.")
        let (model, _) = await make(source)
        await model.move(40, toProject: 2).value
        #expect(model.loose.contains { $0.id == 40 })
        #expect(model.shown.details[2]?.steps.contains { $0.id == 40 } == false)
    }

    @Test func aWriteThatFailsPartWayIsTakenBack() async {
        let source = FakeProjects()
        source.refuse = ("link", "Task 13 is gone.")
        let (model, notes) = await make(source)
        await model.placeIdea(16, after: 13).value
        #expect(source.writes == ["idea 16 false", "link 16 after 13", "undo change-1"])
        #expect(source.task(16)?.isIdea == true)
        #expect(model.step(16)?.isIdea == true)
        #expect(notes.last?.text == "Couldn't place it. Task 13 is gone.")
    }

    @Test func aRefusedStatusChangeComesBack() async {
        let source = FakeProjects()
        source.refuse = ("update-project", "Woozy Todo is busy.")
        let (model, _) = await make(source)
        await model.setStatus(project: 1, .done).value
        #expect(model.project(1)?.status == .active)
    }

    // MARK: The on-device model

    @Test func sortWithAIShowsAPreviewAndWritesNothingUntilApply() async {
        let source = FakeProjects()
        let planner = FakePlanner()
        planner.order = PlanProposal(add: [StepLink(task: 14, after: 12)], remove: [StepLink(task: 14, after: 10)], order: [12, 14, 13, 15],
                                     newSteps: [ProposedStep(title: "Test the grip", after: [15])], reason: "The kinematics need the wiring first.")
        let (model, notes) = await make(source, planner: planner)
        await model.sortWithAI().value
        #expect(model.proposal?.reason == "The kinematics need the wiring first.")
        #expect(model.previewDetail?.steps.first { $0.id == 14 }?.after == [12])
        #expect(model.previewDetail?.steps.contains { $0.title == "Test the grip" && $0.id < 0 } == true)
        #expect(model.previewLayout != nil)
        #expect(model.proposedAdds == [StepLink(task: 14, after: 12)])
        #expect(model.detail?.steps.first { $0.id == 14 }?.after == [10], "the real tree is unchanged")
        #expect(source.writes.isEmpty, "nothing written before Apply")

        let write = model.applyProposal()
        #expect(model.proposal == nil)
        #expect(model.detail?.steps.first { $0.id == 14 }?.after == [12], "drawn at once")
        await write.value
        #expect(source.writes == ["add Test the grip after [15]", "plan +[\"14>12\"] -[\"14>10\"] [12, 14, 13, 15]"])
        #expect(source.task(14)?.after == [12])
        #expect(notes.last?.text == "Sorted Robot arm")
        notes.last?.run?()
        #expect(await waitFor { source.writes.count == 4 })
        #expect(source.writes.suffix(2) == ["undo change-2", "undo change-1"])
        #expect(source.task(14)?.after == [10])
    }

    @Test func cancelDropsThePreview() async {
        let source = FakeProjects()
        let planner = FakePlanner()
        planner.order = PlanProposal(add: [StepLink(task: 14, after: 12)], reason: "x")
        let (model, _) = await make(source, planner: planner)
        await model.sortWithAI().value
        model.cancelProposal()
        #expect(model.proposal == nil && model.previewDetail == nil && model.previewLayout == nil)
        await model.applyProposal().value
        #expect(source.writes.isEmpty)
    }

    @Test func aProposalForStepsGoneSinceIsTrimmed() async {
        let source = FakeProjects()
        let planner = FakePlanner()
        planner.order = PlanProposal(add: [StepLink(task: 14, after: 99), StepLink(task: 15, after: 14)], order: [99, 15, 14])
        let (model, _) = await make(source, planner: planner)
        await model.sortWithAI().value
        await model.applyProposal().value
        #expect(source.writes == ["plan +[\"15>14\"] -[] [15, 14]"])
    }

    @Test func switchingProjectDropsThePreview() async {
        let planner = FakePlanner()
        planner.order = PlanProposal(add: [StepLink(task: 14, after: 12)])
        let (model, _) = await make(planner: planner)
        await model.sortWithAI().value
        #expect(model.proposal != nil)
        await model.select(2).value
        #expect(model.proposal == nil)
    }

    @Test func aFailedSortSaysWhy() async {
        let planner = FakePlanner()
        planner.failure = "The model is busy."
        let (model, notes) = await make(planner: planner)
        await model.sortWithAI().value
        #expect(model.proposal == nil && !model.aiBusy)
        #expect(notes.last?.text == "Couldn't sort it. The model is busy.")
    }

    @Test func noModelNoAI() async {
        let planner = FakePlanner()
        planner.isAvailable = false
        let (model, _) = await make(planner: planner)
        #expect(!model.canPlan)
        await model.sortWithAI().value
        #expect(planner.asked.isEmpty)
        let (bare, _) = await make(planner: nil)
        #expect(!bare.canPlan)
    }

    @Test func aPlannedNewProjectIsReviewedThenCreatedInOrder() async {
        let source = FakeProjects()
        let planner = FakePlanner()
        // The second waits on the third, so the third is added first.
        planner.steps = [ProposedStep(title: "Sketch the layout", after: []), ProposedStep(title: "Build it", after: [2]),
                         ProposedStep(title: "Buy timber", after: [0]), ProposedStep(title: "Drop me", after: [])]
        let (model, notes) = await make(source, planner: planner)
        await model.planSteps(name: "Bookshelf", goal: "A shelf for the studio").value
        #expect(model.proposedSteps.count == 4)
        #expect(source.writes.isEmpty, "a plan is only shown")
        model.removeProposedStep(at: 3)
        model.renameProposedStep(at: 2, to: "Buy pine")
        let write = model.createProject(name: "Bookshelf", icon: "books.vertical", color: "#336699", steps: model.proposedSteps)
        #expect(model.selectedProject?.name == "Bookshelf")
        #expect(model.detail?.steps.count == 3)
        #expect(model.proposedSteps.isEmpty)
        await write.value
        #expect(source.writes == ["create Bookshelf", "add Sketch the layout after []", "add Buy pine after [102]", "add Build it after [103]"])
        #expect(model.selectedProjectID == 101)
        #expect(model.detail?.steps.count == 3)
        #expect(notes.last?.text == "Bookshelf is a project")
    }

    @Test func aNewProjectWhoseStepsWillNotAddIsStillMadeAndSaysSo() async {
        let source = FakeProjects()
        source.refuse = ("add", "Woozy Todo is busy.")
        let (model, notes) = await make(source)
        await model.createProject(name: "Bookshelf", icon: nil, color: nil,
                                  steps: [ProposedStep(title: "Buy timber", after: []), ProposedStep(title: "Build it", after: [0])]).value
        #expect(source.writes == ["create Bookshelf", "add Buy timber after []"])
        #expect(model.projects.contains { $0.id == 101 && $0.name == "Bookshelf" })
        #expect(model.selectedProjectID == 101)
        #expect(notes.last?.text == "Bookshelf is a project; some steps didn't add")
    }

    @Test func aPlanLeftInTheSheetIsNotUsedUnlessPassed() async {
        let source = FakeProjects()
        let planner = FakePlanner()
        planner.steps = [ProposedStep(title: "Sketch", after: [])]
        let (model, _) = await make(source, planner: planner)
        await model.planSteps(name: "Shelf", goal: "").value
        await model.createProject(name: "Something else", icon: nil, color: nil).value
        #expect(source.writes == ["create Something else"])
    }

    @Test func aRefusedNewProjectGoesAway() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        await model.createProject(name: "Robot arm", icon: nil, color: nil).value
        #expect(model.projects.filter { $0.name == "Robot arm" }.count == 1)
        #expect(model.selectedProjectID == 1, "back to what was open")
        #expect(notes.last?.text == "Couldn't make it. There is already a project called Robot arm.")
    }

    @Test func dependencyOrderPutsWhatIsWaitedOnFirst() {
        let steps = [ProposedStep(title: "c", after: [1]), ProposedStep(title: "b", after: [2]), ProposedStep(title: "a", after: []),
                     ProposedStep(title: "x", after: [4]), ProposedStep(title: "y", after: [3])]
        let order = ProjectsModel.dependencyOrder(steps)
        #expect(Array(order.prefix(3)) == [2, 1, 0])
        #expect(Set(order) == Set(0..<5), "a loop still adds every step")
    }

    // MARK: Table and board

    @Test func theTableGroupsByProjectAndHidesDone() async {
        let (model, _) = await make()
        let sections = model.tableSections
        #expect(sections.map(\.title) == ["Robot arm", "Fernhill rebrand", "TPX2041", "Not in a project"])
        #expect(sections[0].rows.map(\.id) == [12, 13, 14, 15, 16], "tree order, done hidden")
        #expect(sections[3].rows.map(\.id) == [40, 41])
        model.table.hideDone = false
        #expect(model.tableSections[0].rows.map(\.id) == [10, 11, 12, 13, 14, 15, 16])
    }

    @Test func theTableFiltersByProjectAndStatus() async {
        let (model, _) = await make()
        model.table.scope = .project(1)
        model.table.standing = .canStart
        model.table.group = .none
        #expect(model.tableSections.flatMap(\.rows).map(\.id) == [14], "an idea is not on the tree, so it cannot start yet")
        model.table.scope = .loose
        model.table.standing = nil
        #expect(model.tableSections.flatMap(\.rows).map(\.id) == [40, 41])
    }

    @Test func theTableGroupsByStatus() async {
        let (model, _) = await make()
        model.table.group = .status
        model.table.hideDone = false
        let sections = model.tableSections
        #expect(sections.map(\.title) == ["Doing now", "Can start", "Waiting", "Done", "Ideas"])
        #expect(sections[0].rows.map(\.id) == [12])
        #expect(sections[1].rows.allSatisfy { !$0.step.isIdea })
        #expect(sections[2].rows.map(\.id) == [13, 15])
        #expect(sections[4].rows.map(\.id) == [16])
        #expect(!sections[4].acceptsDrops && sections[1].acceptsDrops)
    }

    @Test func theTableSorts() async {
        let (model, _) = await make()
        model.table.group = .none
        model.table.sort = .due
        #expect(Array(model.tableSections[0].rows.map(\.id).prefix(3)) == [40, 20, 14])
        model.table.sort = .priority
        #expect(Array(model.tableSections[0].rows.map(\.id).prefix(2)) == [20, 12])
        #expect(model.tableSections[0].rows.last?.id == 14)
        model.table.sort = .title
        #expect(model.tableSections[0].rows.first?.step.title == "Calibrate each servo")
    }

    @Test func theBoardHasItsFourColumns() async {
        let (model, _) = await make()
        model.table.scope = .project(1)
        let columns = model.boardColumns
        #expect(columns.map(\.standing.label) == ["Doing now", "Can start", "Waiting", "Done"])
        #expect(columns[0].rows.map(\.id) == [12])
        #expect(columns[1].rows.map(\.id) == [14], "ideas are in no column")
        #expect(columns[3].rows.isEmpty, "done hidden")
        model.table.hideDone = false
        #expect(model.boardColumns[3].rows.map(\.id) == [10, 11])
    }

    // MARK: Drags and done tasks

    @Test func aDropActsOnlyOnTheDragThatStartedHere() async {
        let (model, _) = await make()
        #expect(model.dropMatches("Pick up dry cleaning") == nil, "no drag, no drop")
        model.beginDrag(.loose(40))
        #expect(model.dropMatches("Pick up dry cleaning") == .loose(40))
        #expect(model.dragging == .loose(40))
        // A cancelled drag stays set; text dragged in from elsewhere then changes nothing and clears it.
        #expect(model.dropMatches("Some text from another app") == nil)
        #expect(model.dragging == nil)
        model.beginDrag(.loose(40))
        #expect(model.dropMatches(nil) == nil && model.dragging == nil)
    }

    @Test func aDoneTaskComesBackOnlyByUndoingTheClickThatFinishedIt() async {
        let source = FakeProjects()
        let (model, notes) = await make(source)
        // Done before this session: the engine keeps it done, so nothing is sent.
        #expect(!model.canReopen(10))
        await model.setStatus(task: 10, .todo).value
        await model.drop(task: 11, on: .canStart).value
        #expect(source.writes.isEmpty)
        #expect(notes.last?.text == "Done stays done. Use Undo straight after to take it back.")
        #expect(model.step(10)?.status == .done)

        await model.setStatus(task: 12, .done).value
        #expect(model.canReopen(12))
        await model.setStatus(task: 12, .inProgress).value
        #expect(source.writes == ["status 12 done", "undo change-1"], "it was in progress before, so the undo is enough")
        #expect(model.step(12)?.status == .inProgress)
        #expect(!model.canReopen(12))

        await model.setStatus(task: 14, .done).value
        await model.drop(task: 14, on: .canStart).value
        #expect(model.step(14)?.status == .todo)
        await model.setStatus(task: 14, .done).value
        await model.setStatus(task: 14, .inProgress).value
        #expect(source.writes.suffix(3) == ["status 14 done", "undo change-3", "status 14 in_progress"])
        #expect(model.step(14)?.status == .inProgress)
    }

    @Test func noWoozyTodoNoWrites() async {
        let model = ProjectsModel()
        #expect(!model.isOn)
        await model.refresh()
        await model.addStep("x", project: nil).value
        #expect(model.status == .idle && model.loose.isEmpty)
    }
}

@MainActor
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}
