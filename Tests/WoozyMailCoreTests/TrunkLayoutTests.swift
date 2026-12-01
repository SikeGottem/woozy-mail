// Tests the Trunk layout: lanes, rows, goal, now line, wires, stubs and short words, against the prototype's robot arm and edge cases.
import Foundation
import Testing
import WoozyMailCore

@Suite struct TrunkLayoutTests {
    /// The prototype's robot arm, in the prototype's listing order as sort order.
    static let robotArm: [ProjectStep] = [
        ProjectStep(id: 1, title: "Pick the servos", status: .done, sortOrder: 0, after: []),
        ProjectStep(id: 2, title: "Order parts", status: .done, sortOrder: 1, after: [1]),
        ProjectStep(id: 3, title: "Print the base and shoulder", status: .done, sortOrder: 2, after: [2]),
        ProjectStep(id: 4, title: "Wire the servo driver to the Pi", status: .inProgress, sortOrder: 3, after: [3]),
        ProjectStep(id: 6, title: "Calibrate each servo's range", sortOrder: 4, after: [4]),
        ProjectStep(id: 7, title: "First reach test", sortOrder: 5, after: [6, 5]),
        ProjectStep(id: 10, title: "Pick up a cup and put it down", sortOrder: 6, after: [7, 8]),
        ProjectStep(id: 5, title: "Write the inverse kinematics", sortOrder: 7, after: [1]),
        ProjectStep(id: 9, title: "Measure what it should lift", sortOrder: 8, after: []),
        ProjectStep(id: 8, title: "Design the gripper", sortOrder: 9, after: [9]),
        ProjectStep(id: 11, title: "Mount a camera", sortOrder: 10, isIdea: true),
    ]

    static func cells(_ l: TrunkLayout) -> [Int: [Int]] {
        Dictionary(uniqueKeysWithValues: l.nodes.map { ($0.id, [$0.lane, $0.row]) })
    }

    static func assertSound(_ l: TrunkLayout) {
        let cells = l.nodes.map { [$0.lane, $0.row] }
        #expect(Set(cells).count == cells.count, "two steps share a cell")
        for w in l.wires { #expect(w.toRow > w.fromRow, "wire \(w.id) runs upward") }
        #expect(l.nodes.allSatisfy { $0.lane >= 0 && $0.lane < 4 })
    }

    @Test func robotArmMatchesThePrototype() {
        let l = TrunkLayout(steps: Self.robotArm)
        #expect(Self.cells(l) == [
            1: [0, 0], 2: [0, 1], 3: [0, 2], 4: [0, 3], 6: [0, 4], 7: [0, 5], 10: [0, 6],
            5: [1, 3], 9: [2, 3], 8: [2, 4],
        ])
        let state = Dictionary(uniqueKeysWithValues: l.nodes.map { ($0.id, $0.state) })
        #expect(state == [1: .done, 2: .done, 3: .done, 4: .doingNow, 6: .waiting, 7: .waiting, 10: .waiting,
                          5: .canStart, 9: .canStart, 8: .waiting])
        #expect(l.goalID == 10)
        #expect(l.node(10)?.isGoal == true)
        #expect(l.nowLineAfterRow == 2)
        #expect(l.compressedRowCount == 3)
        #expect(l.nodes.filter(\.isCompressed).map(\.id).sorted() == [1, 2, 3])
        #expect(l.rowCount == 7 && l.laneCount == 3)
        #expect(l.node(11) == nil, "ideas stay off the tree")
        #expect(l.canStartCount == 2 && l.doneCount == 3)

        #expect(l.node(10)?.meta == "After first reach test and the gripper")
        #expect(l.node(7)?.meta == "After calibrating each servo's range and the inverse kinematics")
        #expect(l.node(6)?.meta == "After the servo driver")
        #expect(l.node(4)?.meta == "Doing now")
        #expect(l.node(5)?.meta == "Can start")
        #expect(l.node(1)?.meta == nil)

        let wires = Dictionary(uniqueKeysWithValues: l.wires.map { ($0.id, $0) })
        #expect(Set(wires.keys) == ["1-2", "2-3", "3-4", "4-6", "6-7", "5-7", "7-10", "8-10", "1-5", "9-8"])
        #expect(wires["1-5"]?.kind == .branchOut)
        #expect(wires["5-7"]?.kind == .joinBack)
        #expect(wires["8-10"]?.kind == .joinBack)
        #expect(wires["9-8"]?.kind == .straight)
        #expect(wires["3-4"]?.kind == .straight)
        #expect(l.wires.filter(\.done).map(\.id).sorted() == ["1-2", "1-5", "2-3", "3-4"])
        #expect(wires["8-10"].map { [$0.fromLane, $0.fromRow, $0.toLane, $0.toRow] } == [2, 4, 0, 6])

        #expect(l.laneLabels.map(\.text) == ["Inverse kinematics", "Gripper"])
        #expect(l.laneLabels.map { [$0.lane, $0.row] } == [[1, 3], [2, 3]])
        #expect(l.laneLabels.last?.stepIDs == [9, 8])
        #expect(l.stubs.isEmpty && l.ignoredLinks.isEmpty)
        #expect(l.whereItsAt == "Wiring the servo driver, 2 more can start")
        Self.assertSound(l)
    }

    @Test func inputOrderDoesNotChangeTheLayout() {
        let a = TrunkLayout(steps: Self.robotArm)
        let b = TrunkLayout(steps: Self.robotArm.reversed())
        #expect(a == b)
    }

    @Test func aChainIsAllTrunk() {
        let steps = [
            ProjectStep(id: 3, title: "C", sortOrder: 2, after: [2]),
            ProjectStep(id: 1, title: "A", status: .done, sortOrder: 0),
            ProjectStep(id: 2, title: "B", sortOrder: 1, after: [1]),
        ]
        let l = TrunkLayout(steps: steps)
        #expect(Self.cells(l) == [1: [0, 0], 2: [0, 1], 3: [0, 2]])
        #expect(l.goalID == 3)
        #expect(l.nowLineAfterRow == 0)
        #expect(l.node(2)?.state == .canStart)
        #expect(l.node(3)?.state == .waiting)
        #expect(l.laneLabels.isEmpty)
        #expect(l.wires.allSatisfy { $0.kind == .straight })
        Self.assertSound(l)
    }

    @Test func nothingDoneLeavesTheNowLineAtTheTop() {
        let l = TrunkLayout(steps: [ProjectStep(id: 1, title: "A"), ProjectStep(id: 2, title: "B", after: [1])])
        #expect(l.nowLineAfterRow == nil)
        #expect(l.compressedRowCount == 0)
        #expect(l.whereItsAt == "1 step can start")
    }

    @Test func multipleSinksPickTheLongestChainThenSortOrder() {
        // Two open sinks: 3 has two steps behind it, 5 one. Then a tie broken by sort order.
        let steps = [
            ProjectStep(id: 1, title: "A", sortOrder: 0),
            ProjectStep(id: 2, title: "B", sortOrder: 1, after: [1]),
            ProjectStep(id: 3, title: "C", sortOrder: 2, after: [2]),
            ProjectStep(id: 4, title: "D", sortOrder: 3),
            ProjectStep(id: 5, title: "E", sortOrder: 4, after: [4]),
        ]
        let l = TrunkLayout(steps: steps)
        #expect(l.goalID == 3)
        #expect(Self.cells(l) == [1: [0, 0], 2: [0, 1], 3: [0, 2], 4: [1, 0], 5: [1, 1]])
        #expect(l.wires.allSatisfy { $0.kind == .straight })

        let tie = [ProjectStep(id: 1, title: "A", sortOrder: 5), ProjectStep(id: 2, title: "B", sortOrder: 9)]
        #expect(TrunkLayout(steps: tie).goalID == 2)
        // A done sink is never the goal while an open one exists.
        let doneSink = [ProjectStep(id: 1, title: "A"), ProjectStep(id: 2, title: "B", status: .done, after: [1]),
                        ProjectStep(id: 3, title: "C", sortOrder: -1)]
        #expect(TrunkLayout(steps: doneSink).goalID == 3)
    }

    @Test func aLoopAlreadyInTheDataIsBrokenByID() {
        let steps = [
            ProjectStep(id: 1, title: "A", sortOrder: 0, after: [2]),
            ProjectStep(id: 2, title: "B", sortOrder: 1, after: [1]),
            ProjectStep(id: 3, title: "C", sortOrder: 2, after: [2]),
        ]
        let l = TrunkLayout(steps: steps)
        #expect(l.ignoredLinks == [StepLink(task: 2, after: 1)])
        #expect(Set(l.wires.map(\.id)) == ["2-1", "2-3"])
        #expect(l.node(2)?.row == 0)
        #expect(l.node(1)?.row == 1 && l.node(3)?.row == 1)
        // Both still really wait on each other, so nothing can start.
        #expect(l.nodes.allSatisfy { $0.state == .waiting })
        #expect(l.goalID == 3)
        #expect(l.whereItsAt == "Everything is waiting")
        #expect(TrunkLayout(steps: steps.reversed()) == l)
        Self.assertSound(l)
    }

    @Test func externalDependenciesBecomeStubsNotLanes() {
        let steps = [
            ProjectStep(id: 1, title: "Draft the signage", sortOrder: 0, after: [50]),
            ProjectStep(id: 2, title: "Print the signs", sortOrder: 1, after: [1, 51, 52, 50]),
        ]
        let external = [
            ExternalStep(id: 50, title: "Approve the signage proof", status: .todo, projectName: "Fernhill rebrand"),
            ExternalStep(id: 51, title: "Buy card stock", status: .done, projectName: nil),
        ]
        let l = TrunkLayout(detail: ProjectDetail(project: ProjectSummary(id: 1, name: "Signs"), steps: steps, external: external))
        #expect(Self.cells(l) == [1: [0, 0], 2: [0, 1]])
        #expect(l.stubs.map(\.id) == ["50>1", "51>2", "50>2"])
        #expect(l.stubs.map(\.index) == [0, 0, 1])
        #expect(l.stubs[0].text == "After the signage proof · Fernhill rebrand")
        #expect(l.stubs[1].text == "After buying card stock")
        #expect(l.stubs[1].done)
        #expect(l.stubs.allSatisfy { $0.lane == l.node($0.stepID)!.lane && $0.row == l.node($0.stepID)!.row })
        #expect(l.node(1)?.state == .waiting)
        // The stub above already names the outside task, so the step's own line does not say it again.
        #expect(l.node(1)?.meta == TrunkLayout.NodeState.waiting.word)
        // 52 is unknown and ignored; 51 is done and 50 has its stub, so only the open step inside the project is named.
        #expect(l.node(2)?.meta == "After the signage")
        #expect(l.wires.map(\.id) == ["1-2"])
        #expect(l.whereItsAt == "Waiting on Fernhill rebrand")

        let doneOutside = TrunkLayout(steps: [ProjectStep(id: 1, title: "A", after: [51])], external: external)
        #expect(doneOutside.node(1)?.state == .canStart)
    }

    @Test func skippedStepsAndIdeasAreLeftOff() {
        let steps = [
            ProjectStep(id: 1, title: "A", status: .skipped),
            ProjectStep(id: 2, title: "B", after: [1]),
            ProjectStep(id: 3, title: "Design the logo", isIdea: true),
            ProjectStep(id: 4, title: "C", after: [3]),
        ]
        let l = TrunkLayout(steps: steps)
        #expect(l.nodes.map(\.id).sorted() == [2, 4])
        #expect(l.wires.isEmpty && l.stubs.isEmpty)
        #expect(l.node(2)?.state == .canStart, "a skipped step no longer blocks")
        #expect(l.node(4)?.meta == "After the logo", "an idea still blocks until it is done")
    }

    @Test func emptyHasNothing() {
        let l = TrunkLayout(steps: [])
        #expect(l.isEmpty && l.wires.isEmpty && l.laneLabels.isEmpty && l.stubs.isEmpty)
        #expect(l.goalID == nil && l.nowLineAfterRow == nil)
        #expect(l.rowCount == 0 && l.laneCount == 0 && l.compressedRowCount == 0)
        #expect(l.whereItsAt == "No steps yet")
    }

    @Test func allDoneCompressesEverythingAndKeepsAGoal() {
        let steps = [
            ProjectStep(id: 1, title: "A", status: .done, sortOrder: 0),
            ProjectStep(id: 2, title: "B", status: .done, sortOrder: 1, after: [1]),
            ProjectStep(id: 3, title: "C", status: .done, sortOrder: 2),
        ]
        let l = TrunkLayout(steps: steps)
        #expect(l.goalID == 2)
        #expect(l.nowLineAfterRow == l.rowCount - 1)
        #expect(l.nodes.allSatisfy { $0.isCompressed && $0.state == .done && $0.meta == nil })
        #expect(l.wires.allSatisfy { $0.done })
        #expect(l.whereItsAt == "All done")
    }

    @Test func aDoneStepWaitingOnAnOpenOneSitsBelowTheLine() {
        let steps = [ProjectStep(id: 1, title: "A"), ProjectStep(id: 2, title: "B", status: .done, after: [1]),
                     ProjectStep(id: 3, title: "C", status: .done)]
        let l = TrunkLayout(steps: steps)
        #expect(l.node(3)?.isCompressed == true && l.node(3)?.row == 0)
        #expect(l.node(2)?.isCompressed == false)
        #expect(l.node(1)!.row >= 1 && l.node(2)!.row > l.node(1)!.row)
        #expect(l.nowLineAfterRow == 0)
        Self.assertSound(l)
    }

    @Test func manyStepsStayWithinFourLanes() {
        // A goal waiting on 33 independent steps and a few short chains: far more than three side lanes can hold side by side.
        var steps: [ProjectStep] = []
        for i in 1...33 { steps.append(ProjectStep(id: i, title: "Step \(i)", status: i <= 4 ? .done : .todo, sortOrder: i)) }
        for i in 34...38 { steps.append(ProjectStep(id: i, title: "Follow \(i)", sortOrder: i, after: [i - 30])) }
        steps.append(ProjectStep(id: 100, title: "Goal", sortOrder: 100, after: Array(1...33) + Array(34...38)))
        let l = TrunkLayout(steps: steps)
        #expect(l.nodes.count == 39)
        #expect(l.laneCount <= 4)
        #expect(l.goalID == 100)
        #expect(l.node(100)?.lane == 0)
        #expect(l.node(100)!.row == l.rowCount - 1)
        Self.assertSound(l)
        // Settled steps stay above the line, open ones below it.
        let line = l.nowLineAfterRow ?? -1
        #expect(l.nodes.allSatisfy { $0.isCompressed ? $0.row <= line : $0.row > line })
        #expect(TrunkLayout(steps: steps.shuffled()) == l)
        #expect(TrunkLayout(steps: steps, maxLanes: 2).laneCount <= 2)
    }

    // MARK: Words

    @Test func shortTitlesDropAVerbOnlyWhenItReadsWell() {
        #expect(TrunkLayout.shortTitle("Design the gripper") == "the gripper")
        #expect(TrunkLayout.shortTitle("Write the inverse kinematics") == "the inverse kinematics")
        #expect(TrunkLayout.shortTitle("Wire the servo driver to the Pi") == "the servo driver")
        #expect(TrunkLayout.shortTitle("Calibrate each servo's range") == "calibrating each servo's range")
        #expect(TrunkLayout.shortTitle("First reach test") == "first reach test")
        #expect(TrunkLayout.shortTitle("Reply to Juno about the kiln") == "replying to Juno")
        #expect(TrunkLayout.shortTitle("Maren signs off the proof.") == "Maren signs off the proof")
        #expect(TrunkLayout.shortTitle("TPX2041 site analysis") == "TPX2041 site analysis")
        #expect(TrunkLayout.shortTitle("Design the") == "designing the")
        #expect(TrunkLayout.shortTitle("Order parts") == "ordering parts")
        #expect(TrunkLayout.shortTitle("Pick up a cup and put it down") == "picking up a cup…")
        #expect(TrunkLayout.shortTitle("Collect every single receipt and invoice and statement") == "Collect every single receipt…")
        #expect(TrunkLayout.shortTitle("   ") == "")
    }

    @Test func afterTextJoinsWithAnd() {
        #expect(TrunkLayout.afterText(["the wiring"]) == "After the wiring")
        #expect(TrunkLayout.afterText(["a", "b"]) == "After a and b")
        #expect(TrunkLayout.afterText(["a", "b", "c"]) == "After a, b and c")
        #expect(TrunkLayout.stubText(title: "Approve the signage proof", projectName: "Fernhill rebrand")
            == "After the signage proof · Fernhill rebrand")
    }

    @Test func whereItsAtFromASummary() {
        func p(_ status: ProjectStatus = .active, open: Int = 5, done: Int = 3, now: String? = nil, canStart: Int = 0) -> String {
            TrunkLayout.whereItsAt(ProjectSummary(id: 1, name: "X", status: status, openCount: open, doneCount: done, nowTitle: now,
                                                  canStartCount: canStart))
        }
        #expect(p(now: "Wire the servo driver to the Pi", canStart: 2) == "Wiring the servo driver, 2 more can start")
        #expect(p(now: "Reply to Juno about the kiln") == "Replying to Juno")
        #expect(p(now: "Playtest build", canStart: 1) == "Playtest build, 1 more can start")
        #expect(p(canStart: 2) == "2 steps can start")
        #expect(p() == "Everything is waiting")
        #expect(p(open: 0) == "All done")
        #expect(p(open: 0, done: 0) == "No steps yet")
        #expect(p(.onHold, canStart: 2) == "On hold")
        #expect(p(.done) == "Done")
        #expect(p(.archived) == "Archived")
    }
}
