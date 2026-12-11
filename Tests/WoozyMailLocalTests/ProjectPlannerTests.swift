// Tests the project planner's checks on what a model says (unknown numbers, loops, done steps, order completion, caps, titles) and the planner itself against a fake model, plus one real-model smoke test that runs only when WOOZY_PLANNER_SMOKE=1.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailLocal

private func step(_ id: Int, _ title: String, _ status: StepStatus = .todo, after: [Int] = [], sort: Int? = nil, idea: Bool = false) -> ProjectStep {
    ProjectStep(id: id, title: title, status: status, sortOrder: sort ?? id, after: after, isIdea: idea, projectID: 1)
}

private func detail(_ steps: [ProjectStep]) -> ProjectDetail {
    ProjectDetail(project: ProjectSummary(id: 1, name: "Robot arm"), steps: steps)
}

/// Ids 10, 20, 30, 40, 50 are numbers 1 to 5. 10 is done; 30 waits on 20; 40 is doing now.
private let base = detail([
    step(10, "Buy servos", .done), step(20, "Print the frame"), step(30, "Assemble the arm", after: [20, 10]),
    step(40, "Write the driver", .inProgress), step(50, "Calibrate"),
])

private func links(_ proposal: PlanProposal) -> [[Int]] { proposal.add.map { [$0.task, $0.after] } }

@Suite struct ProjectPlanRulesTests {
    @Test func unknownNumbersAndSelfLinksAreDropped() {
        let raw = RawOrder(order: [9, 0, -1, 2], add: [(2, 2), (7, 2), (5, 99), (5, 2)], newSteps: [RawNewStep(title: "Test the grip", after: [42, 3])])
        let proposal = ProjectPlanRules.proposal(raw, for: base)
        #expect(links(proposal) == [[50, 20]])
        #expect(proposal.newSteps == [ProposedStep(title: "Test the grip", after: [30])])
        #expect(proposal.order.first == 40, "the step under way leads")
        #expect(proposal.order.dropFirst().first == 20)
    }

    @Test func linksTouchingDoneStepsAreDropped() {
        // Number 1 is done: it cannot start waiting, and waiting on it means nothing.
        let raw = RawOrder(add: [(1, 2), (5, 1)])
        #expect(ProjectPlanRules.proposal(raw, for: base).add.isEmpty)
    }

    @Test func aStepAlreadyUnderWayDoesNotStartWaiting() {
        // Number 4 is doing now.
        #expect(ProjectPlanRules.proposal(RawOrder(add: [(4, 2)]), for: base).add.isEmpty)
    }

    @Test func existingLinksAreNotAddedAgain() {
        #expect(ProjectPlanRules.proposal(RawOrder(add: [(3, 2)]), for: base).add.isEmpty)
    }

    @Test func aLinkThatMakesALoopIsDropped() {
        // 30 waits on 20, so 20 waiting on 30 is a loop. And 50 -> 30 then 30 -> 50 is a loop made inside one answer.
        let raw = RawOrder(add: [(2, 3), (5, 3), (3, 5)])
        let proposal = ProjectPlanRules.proposal(raw, for: base)
        #expect(links(proposal) == [[50, 30]])
    }

    @Test func aLongLoopThroughSeveralAddsIsDropped() {
        let steps = detail([step(1, "A"), step(2, "B"), step(3, "C")])
        // 1 waits on 2, 2 waits on 3, then 3 waits on 1 would close it.
        let proposal = ProjectPlanRules.proposal(RawOrder(add: [(1, 2), (2, 3), (3, 1)]), for: steps)
        #expect(links(proposal) == [[1, 2], [2, 3]])
    }

    @Test func removingALinkLetsTheReverseBeAdded() {
        let raw = RawOrder(add: [(2, 3)], remove: [(3, 2)])
        let proposal = ProjectPlanRules.proposal(raw, for: base)
        #expect(proposal.remove == [StepLink(task: 30, after: 20)])
        #expect(links(proposal) == [[20, 30]])
    }

    @Test func removalsOfLinksThatDoNotExistAreDropped() {
        #expect(ProjectPlanRules.proposal(RawOrder(remove: [(5, 2), (3, 4)]), for: base).remove.isEmpty)
    }

    @Test func aLinkBothAddedAndRemovedIsDropped() {
        let proposal = ProjectPlanRules.proposal(RawOrder(add: [(3, 2)], remove: [(3, 2)]), for: base)
        #expect(proposal.add.isEmpty && proposal.remove.isEmpty)
    }

    @Test func orderHoldsEachOpenStepOnceAndAppendsMissingOnes() {
        // Open: 20, 30, 40, 50. The model repeats 5, names the done step 1 and an unknown 8, and forgets the rest.
        let proposal = ProjectPlanRules.proposal(RawOrder(order: [5, 1, 5, 8, 4]), for: base)
        #expect(proposal.order == [40, 50, 20, 30])
    }

    @Test func aStepUnderWayGoesFirstWhereverTheModelPutsIt() {
        // The model puts the step in progress (number 4) last; work in hand comes before new work.
        let proposal = ProjectPlanRules.proposal(RawOrder(order: [2, 5, 3, 4]), for: base)
        #expect(proposal.order == [40, 20, 50, 30])
        #expect(ProjectPlanRules.underWayFirst([1, 2, 3, 4], underWay: [3, 4]) == [3, 4, 1, 2])
    }

    @Test func orderAppendsMissingInCurrentSortOrder() {
        let steps = detail([step(1, "A", sort: 30), step(2, "B", sort: 10), step(3, "C", sort: 20)])
        #expect(ProjectPlanRules.proposal(RawOrder(order: []), for: steps).order == [2, 3, 1])
    }

    @Test func orderNeverPutsAStepBeforeWhatItWaitsOn() {
        // The model puts 30 first although it waits on 20.
        let proposal = ProjectPlanRules.proposal(RawOrder(order: [3, 5, 2, 4]), for: base)
        #expect(proposal.order == [40, 50, 20, 30])
    }

    @Test func orderFollowsNewLinks() {
        let proposal = ProjectPlanRules.proposal(RawOrder(order: [2, 5, 4, 3], add: [(2, 5)]), for: base)
        #expect(proposal.order == [40, 50, 20, 30])
    }

    @Test func ideasAndSkippedStepsAreNeverNumberedOrOrdered() {
        let steps = detail([step(1, "A"), step(2, "An idea", idea: true), step(3, "Dropped", .skipped), step(4, "B")])
        // Numbers are 1 -> id 1 and 2 -> id 4 only.
        let proposal = ProjectPlanRules.proposal(RawOrder(order: [2, 3, 1], add: [(2, 3)]), for: steps)
        #expect(proposal.order == [4, 1])
        #expect(proposal.add.isEmpty)
    }

    @Test func newStepsAreCappedAtThreeForOrder() {
        let many = (1...6).map { RawNewStep(title: "Extra step \($0)", after: []) }
        #expect(ProjectPlanRules.proposal(RawOrder(newSteps: many), for: base).newSteps.count == 3)
    }

    @Test func newStepsSkipEmptyDuplicatesAndExistingTitles() {
        let raw = RawOrder(newSteps: [RawNewStep(title: "   ", after: []), RawNewStep(title: "print the frame.", after: []),
                                      RawNewStep(title: "Pack it up", after: [5, 1]), RawNewStep(title: "PACK IT UP", after: [])])
        let proposal = ProjectPlanRules.proposal(raw, for: base)
        // "Print the frame" exists already. Number 1 is done, so only 5 (id 50) stays.
        #expect(proposal.newSteps == [ProposedStep(title: "Pack it up", after: [50])])
    }

    @Test func emptyReasonGetsAPlainDefault() {
        #expect(!ProjectPlanRules.proposal(RawOrder(), for: base).reason.isEmpty)
        #expect(ProjectPlanRules.proposal(RawOrder(reason: "  Frame first,\n then the arm. "), for: base).reason == "Frame first, then the arm.")
    }

    @Test func loopsAlreadyInTheDataDoNotHangTheOrder() {
        let looped = detail([step(1, "A", after: [2]), step(2, "B", after: [1]), step(3, "C")])
        #expect(Set(ProjectPlanRules.proposal(RawOrder(order: [3, 1, 2]), for: looped).order) == [1, 2, 3])
    }

    // MARK: Steps for a new project

    @Test func stepsMapNumbersToIndexes() {
        let raw = [RawNewStep(title: "Design the arm", after: []), RawNewStep(title: "Print parts", after: [1]),
                   RawNewStep(title: "Write firmware", after: [1]), RawNewStep(title: "Assemble", after: [2, 3])]
        let steps = ProjectPlanRules.steps(raw)
        #expect(steps.map(\.after) == [[], [0], [0], [1, 2]])
    }

    @Test func stepsDropUnknownSelfForwardAndLoopingNumbers() {
        let raw = [RawNewStep(title: "One", after: [1, 9, 0, 2]), RawNewStep(title: "Two", after: [1, 3]), RawNewStep(title: "Three", after: [2, 3])]
        // One waits on Two (self and unknown numbers dropped). Two waiting on One would be a loop, so only Three stays. Three
        // waiting on Two would close the loop One -> Two -> Three -> Two, so it goes, and so does its self link.
        let steps = ProjectPlanRules.steps(raw)
        #expect(steps.map(\.after) == [[1], [2], []])
    }

    @Test func stepsRemapAfterEmptyTitlesAreDropped() {
        let raw = [RawNewStep(title: "First", after: []), RawNewStep(title: " ", after: []), RawNewStep(title: "Third", after: [1, 2])]
        let steps = ProjectPlanRules.steps(raw)
        #expect(steps.map(\.title) == ["First", "Third"])
        #expect(steps[1].after == [0])
    }

    @Test func stepsAreCappedAtTwelve() {
        let raw = (1...20).map { RawNewStep(title: "Step number \($0)", after: $0 > 1 ? [$0 - 1] : []) }
        let steps = ProjectPlanRules.steps(raw)
        #expect(steps.count == 12)
        #expect(steps.last?.after == [10])
    }

    // MARK: Titles

    @Test func titlesAreTidied() {
        #expect(ProjectPlanRules.cleanTitle("  3.  order the servos. ") == "Order the servos")
        #expect(ProjectPlanRules.cleanTitle("- print   the frame") == "Print the frame")
        #expect(ProjectPlanRules.cleanTitle("\"Test the grip\"") == "Test the grip")
        #expect(ProjectPlanRules.cleanTitle("Order The Servos From Supplier") == "Order the servos from supplier")
        #expect(ProjectPlanRules.cleanTitle("Email Priya about the TPX2041 brief") == "Email Priya about the TPX2041 brief")
        #expect(ProjectPlanRules.cleanTitle("  .  ") == "")
        #expect(ProjectPlanRules.cleanTitle(String(repeating: "word ", count: 60)).count <= 100)
    }
}

// MARK: The planner against a fake model

private final class FakeModel: ProjectPlanModel, @unchecked Sendable {
    var state: LocalAvailability = .ready
    var orderAnswer = RawOrder()
    var stepsAnswer: [RawNewStep] = []
    private(set) var prompts: [String] = []
    private(set) var instructions: [String] = []
    func availability() -> LocalAvailability { state }
    func order(instructions: String, prompt: String) async throws -> RawOrder { self.instructions.append(instructions); prompts.append(prompt); return orderAnswer }
    func steps(instructions: String, prompt: String) async throws -> [RawNewStep] { self.instructions.append(instructions); prompts.append(prompt); return stepsAnswer }
}

@Suite struct LocalProjectPlannerTests {
    @Test func theModelSeesNumberedLinesWithStatusAndWaits() async throws {
        let fake = FakeModel()
        fake.orderAnswer = RawOrder(order: [2, 5, 4, 3], reason: "Frame first.")
        let proposal = try await LocalProjectPlanner(model: fake).proposeOrder(project: base)
        #expect(proposal.order == [40, 20, 50, 30])
        let prompt = try #require(fake.prompts.first)
        #expect(prompt.contains("1. [done] Buy servos (waits on nothing)"))
        #expect(prompt.contains("3. [open] Assemble the arm (waits on 1, 2)"))
        #expect(prompt.contains("4. [doing now] Write the driver"))
        #expect(!prompt.contains("id"))
    }

    @Test func theInstructionsAskForRealDependenciesOnly() {
        #expect(ProjectPlanPrompts.orderInstructions.contains("truly cannot start before"))
        #expect(ProjectPlanPrompts.orderInstructions.contains("parallel"))
        #expect(ProjectPlanPrompts.orderInstructions.contains("unblocks the most"))
    }

    @Test func unavailableModelIsReportedAndRefusesToPlan() async {
        let fake = FakeModel()
        fake.state = .off("no")
        let planner = LocalProjectPlanner(model: fake)
        #expect(!planner.isAvailable)
        await #expect(throws: MailError.self) { try await planner.proposeOrder(project: base) }
        await #expect(throws: MailError.self) { try await planner.proposeSteps(name: "X", goal: "") }
        #expect(fake.prompts.isEmpty)
    }

    @Test func nothingOpenMeansNoModelCall() async {
        let fake = FakeModel()
        let allDone = detail([step(1, "A", .done)])
        await #expect(throws: MailError.self) { try await LocalProjectPlanner(model: fake).proposeOrder(project: allDone) }
        #expect(fake.prompts.isEmpty)
    }

    @Test func proposeStepsReturnsCheckedSteps() async throws {
        let fake = FakeModel()
        fake.stepsAnswer = [RawNewStep(title: "Sketch the layout", after: []), RawNewStep(title: "Build it", after: [1, 2])]
        let steps = try await LocalProjectPlanner(model: fake).proposeSteps(name: "Shed", goal: "Build a shed")
        #expect(steps == [ProposedStep(title: "Sketch the layout", after: []), ProposedStep(title: "Build it", after: [0])])
        #expect(try #require(fake.prompts.first).contains("Goal: Build a shed"))
    }

    @Test func emptyAnswerOrNameIsAnError() async {
        let fake = FakeModel()
        await #expect(throws: MailError.self) { try await LocalProjectPlanner(model: fake).proposeSteps(name: "Shed", goal: "") }
        await #expect(throws: MailError.self) { try await LocalProjectPlanner(model: fake).proposeSteps(name: "  ", goal: "") }
    }

    @Test func planNumberingCapsUnreferencedDoneStepsAndBoundsPrompt() {
        var steps = (1...20).map { step($0, "Completed milestone \($0) with a long description", .done) }
        steps.append(step(21, "Open step depending on milestone 2", .todo, after: [2]))
        steps.append(step(22, "Independent open step", .todo))
        let project = detail(steps)
        let numbering = PlanNumbering(project)
        let doneIncluded = numbering.steps.filter { $0.status == .done }
        #expect(doneIncluded.count == PlanNumbering.maxDoneSteps)
        #expect(doneIncluded.contains { $0.id == 2 }, "done step referenced by an open step is kept")
        #expect(numbering.number(of: 21) != nil && numbering.number(of: 22) != nil)
        let prompt = ProjectPlanPrompts.order(for: project, numbering: numbering, maxCharacters: 300)
        #expect(prompt.count <= 300)
    }
}

// MARK: Real model, off unless asked for

@Suite struct ProjectPlannerSmokeTests {
    /// Run with `WOOZY_PLANNER_SMOKE=1 swift test --filter ProjectPlannerSmokeTests`. Uses the real on-device model; reads and writes nothing else.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOOZY_PLANNER_SMOKE"] == "1"))
    func robotArm() async throws {
        let planner = LocalProjectPlanner()
        print("SMOKE available:", planner.isAvailable)
        guard planner.isAvailable else { return }
        let robot = detail([
            step(1, "Buy servos and a controller board", .done), step(2, "Design the arm in CAD"), step(3, "Print the arm parts", after: [2]),
            step(4, "Write the servo driver", .inProgress, after: [1]), step(5, "Assemble the arm", after: [3, 4]),
            step(6, "Tune the motion", after: [5]), step(7, "Wire the power supply"), step(8, "Film a demo", after: [6]),
        ])
        var clock = ContinuousClock.now
        let proposal = try await planner.proposeOrder(project: robot)
        print("SMOKE order took", ContinuousClock.now - clock)
        print("SMOKE order:", proposal.order, "add:", proposal.add, "remove:", proposal.remove, "new:", proposal.newSteps, "reason:", proposal.reason)
        #expect(Set(proposal.order) == [2, 3, 4, 5, 6, 7, 8])

        clock = ContinuousClock.now
        let steps = try await planner.proposeSteps(name: "Robot arm", goal: "Build a small desktop robot arm that can pick up a pen")
        print("SMOKE steps took", ContinuousClock.now - clock)
        for (index, item) in steps.enumerated() { print("SMOKE step", index, item.title, "after", item.after) }
        #expect(!steps.isEmpty)
    }
}
