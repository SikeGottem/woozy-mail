// Tests what a step dropped on another step of the tree means: the links one change adds and takes away, and the drops refused.
import Testing
import WoozyMailCore

@Suite struct StepMoveTests {
    /// 1 done; 2 after 1 (doing now); 3 after 2; 4 after 1; 5 after 3 and 4 (the goal); 6 an idea; 3 also waits on 99, outside.
    static let steps: [ProjectStep] = [
        ProjectStep(id: 1, title: "Pick the servos", status: .done, after: []),
        ProjectStep(id: 2, title: "Wire the servo driver", status: .inProgress, after: [1]),
        ProjectStep(id: 3, title: "Calibrate each servo", after: [2, 99]),
        ProjectStep(id: 4, title: "Write the kinematics", after: [1]),
        ProjectStep(id: 5, title: "Pick up a cup", after: [3, 4]),
        ProjectStep(id: 6, title: "Mount a camera", isIdea: true),
        ProjectStep(id: 7, title: "Measure what it should lift", after: []),
    ]

    @Test func aDropMakesItComeAfterThatStepAlone() {
        let verdict = StepMove.plan(moving: 4, after: 3, steps: Self.steps)
        #expect(verdict == .move(add: [StepLink(task: 4, after: 3)], remove: [StepLink(task: 4, after: 1)]))
    }

    @Test func linksOutsideTheProjectAreKept() {
        let verdict = StepMove.plan(moving: 3, after: 4, steps: Self.steps)
        #expect(verdict == .move(add: [StepLink(task: 3, after: 4)], remove: [StepLink(task: 3, after: 2)]))
        #expect(StepMove.applied([2, 99], add: [StepLink(task: 3, after: 4)], remove: [StepLink(task: 3, after: 2)]) == [99, 4])
    }

    @Test func aJoinOntoOneOfItsOwnStepsKeepsOnlyThatOne() {
        let verdict = StepMove.plan(moving: 5, after: 4, steps: Self.steps)
        #expect(verdict == .move(add: [], remove: [StepLink(task: 5, after: 3)]))
    }

    @Test func aDoneStepCanBeComeAfter() {
        #expect(StepMove.plan(moving: 3, after: 1, steps: Self.steps).isAllowed)
    }

    @Test func ontoItselfIsRefused() {
        #expect(StepMove.plan(moving: 3, after: 3, steps: Self.steps) == .refused(.itself))
    }

    @Test func ontoAStepThatWaitsOnItIsALoop() {
        #expect(StepMove.plan(moving: 3, after: 5, steps: Self.steps) == .refused(.loop), "direct")
        #expect(StepMove.plan(moving: 2, after: 5, steps: Self.steps) == .refused(.loop), "through 3")
    }

    @Test func whereItAlreadyIsChangesNothing() {
        #expect(StepMove.plan(moving: 4, after: 1, steps: Self.steps) == .refused(.unchanged))
        #expect(StepMove.plan(moving: 7, after: nil, steps: Self.steps) == .refused(.unchanged))
    }

    @Test func onlyAnOpenStepOnTheTreeMovesAndOnlyOntoOne() {
        #expect(StepMove.plan(moving: 1, after: 4, steps: Self.steps) == .refused(.notOpen), "done")
        #expect(StepMove.plan(moving: 6, after: 4, steps: Self.steps) == .refused(.notOpen), "an idea")
        #expect(StepMove.plan(moving: -3, after: 4, steps: Self.steps) == .refused(.notOpen), "not written yet")
        #expect(StepMove.plan(moving: 4, after: 6, steps: Self.steps) == .refused(.notOnTree))
        #expect(StepMove.plan(moving: 4, after: 99, steps: Self.steps) == .refused(.notOnTree))
    }

    @Test func theTopMeansWaitingOnNothingInTheProject() {
        let verdict = StepMove.plan(moving: 5, after: nil, steps: Self.steps)
        #expect(verdict == .move(add: [], remove: [StepLink(task: 5, after: 3), StepLink(task: 5, after: 4)]))
        #expect(StepMove.plan(moving: 3, after: nil, steps: Self.steps) == .move(add: [], remove: [StepLink(task: 3, after: 2)]))
    }

    @Test func refusalsHaveShortPlainWords() {
        for why in [StepMove.Refusal.notOpen, .itself, .loop, .unchanged, .notOnTree] {
            #expect(!why.words.isEmpty && why.words.count < 40)
        }
    }
}
