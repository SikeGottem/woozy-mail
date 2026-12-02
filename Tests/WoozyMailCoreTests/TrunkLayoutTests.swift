// Tests the Trunk layout: lanes, rows, goal, now line, wires and their routes, labels, stubs and short words, against the prototype's robot arm, a real-sized arm build and edge cases.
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

    /// A real-sized project: 16 steps, long titles, side chains enough for every lane (the Arm build sample), nothing done.
    static let armBuild: [ProjectStep] = [
        ProjectStep(id: 450, title: "Print the Lego test piece to check printer sizing", sortOrder: 0),
        ProjectStep(id: 451, title: "Print the follower arm parts", sortOrder: 1, after: [450]),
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
        ProjectStep(id: 466, title: "Feel-through gripper with touch feedback", sortOrder: 16, isIdea: true),
    ]

    /// The same a little way in: the test piece done, the follower arm parts in progress.
    static var armBuildUnderWay: [ProjectStep] {
        armBuild.map { step in
            var s = step
            if s.id == 450 { s.status = .done }
            if s.id == 451 { s.status = .inProgress }
            return s
        }
    }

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

        // What can be acted on is named first (the kinematics can start); then by row.
        #expect(l.node(10)?.meta == "After the gripper and first reach test")
        #expect(l.node(7)?.meta == "After the inverse kinematics and calibrating each servo's range")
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

        // A one-step chain's name would only repeat its step, and "Gripper" says nothing about measuring what it should lift.
        #expect(l.laneLabels.isEmpty)
        #expect(l.impliedLinks.isEmpty)
        #expect(wires["1-5"]?.route == .rail(gap: 0, track: 0))
        #expect(wires["8-10"]?.route == .rail(gap: 5, track: 0), "a join into the trunk crosses just above its step")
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

    // MARK: A real-sized project

    /// Every step another wire's straight run passes, other than its own two ends.
    static func passedSteps(_ l: TrunkLayout) -> [String] {
        let cells = Dictionary(uniqueKeysWithValues: l.nodes.map { ([$0.lane, $0.row], $0.id) })
        var passed: [String] = []
        func check(_ w: TrunkLayout.Wire, lane: Int, rows: ClosedRange<Int>?) {
            guard let rows else { return }
            for r in rows { if let id = cells[[lane, r]] { passed.append("\(w.id) passes \(id)") } }
        }
        func range(_ a: Int, _ b: Int) -> ClosedRange<Int>? { a <= b ? a...b : nil }
        for w in l.wires {
            switch w.route {
            case .straight: check(w, lane: w.fromLane, rows: range(w.fromRow + 1, w.toRow - 1))
            case .rail(let g, _):
                check(w, lane: w.fromLane, rows: range(w.fromRow + 1, g))
                check(w, lane: w.toLane, rows: range(g + 1, w.toRow - 1))
            case .port: break
            }
        }
        return passed
    }

    /// Wires that run down the same stretch of one lane without leaving or reaching the same step there: one would read as the
    /// other. In the gap a wire turns in, it uses only the top of the stretch in its source's lane and the bottom in its
    /// target's; a top and a bottom may share one when the top one turns on the higher track.
    static func sharedRuns(_ l: TrunkLayout) -> [String] {
        enum Part { case full, top, bottom }
        var runs: [[Int]: [(wire: TrunkLayout.Wire, part: Part)]] = [:]
        for w in l.wires {
            var cells: [(Int, Int, Part)] = []
            switch w.route {
            case .straight: cells = (w.fromRow..<w.toRow).map { (w.fromLane, $0, .full) }
            case .rail(let g, _):
                cells = (w.fromRow...g).map { (w.fromLane, $0, $0 == g ? .top : .full) } + (g..<w.toRow).map { (w.toLane, $0, $0 == g ? .bottom : .full) }
            case .port: break
            }
            for (lane, r, part) in cells { runs[[lane, r], default: []].append((w, part)) }
        }
        func track(_ w: TrunkLayout.Wire) -> Int { if case .rail(_, let t) = w.route { t } else { -1 } }
        var shared: [String] = []
        for (cell, ws) in runs {
            for a in ws { for b in ws where a.wire.id < b.wire.id {
                if (a.wire.from == b.wire.from && a.wire.fromLane == cell[0]) || (a.wire.to == b.wire.to && a.wire.toLane == cell[0]) { continue }
                switch (a.part, b.part) {
                case (.top, .bottom) where track(a.wire) < track(b.wire): continue
                case (.bottom, .top) where track(b.wire) < track(a.wire): continue
                default: shared.append("\(a.wire.id) & \(b.wire.id) in lane \(cell[0])")
                }
            } }
        }
        return shared
    }

    /// Where an across run in a gap meets another wire's run down a lane in that same gap.
    static func crossings(_ l: TrunkLayout) -> Int {
        var downs: [(lane: Int, gap: Int, id: String)] = []
        for w in l.wires {
            switch w.route {
            case .straight: for g in w.fromRow..<w.toRow { downs.append((w.fromLane, g, w.id)) }
            case .rail(let gap, _):
                for g in w.fromRow..<gap { downs.append((w.fromLane, g, w.id)) }
                for g in (gap + 1)..<max(gap + 1, w.toRow) { downs.append((w.toLane, g, w.id)) }
            case .port: break
            }
        }
        var count = 0
        for w in l.wires {
            guard case .rail(let gap, _) = w.route else { continue }
            let lo = min(w.fromLane, w.toLane), hi = max(w.fromLane, w.toLane)
            count += downs.filter { $0.gap == gap && $0.lane > lo && $0.lane < hi && $0.id != w.id }.count
        }
        return count
    }

    @Test(arguments: [2, 3, 4])
    func aRealProjectDrawsNoFalseLinks(lanes: Int) {
        for steps in [Self.armBuild, Self.armBuildUnderWay] {
            let l = TrunkLayout(steps: steps, maxLanes: lanes)
            Self.assertSound(l)
            #expect(l.laneCount <= lanes)
            #expect(Self.passedSteps(l).isEmpty, "\(Self.passedSteps(l))")
            #expect(Self.sharedRuns(l).isEmpty, "\(Self.sharedRuns(l))")
            #expect(l.gapTracks.allSatisfy { $0 <= 2 }, "\(l.gapTracks)")
            // Implied links are left out of the drawing but kept.
            #expect(Set(l.impliedLinks) == [StepLink(task: 455, after: 453), StepLink(task: 460, after: 453)])
            #expect(!l.wires.contains { l.impliedLinks.contains(StepLink(task: $0.to, after: $0.from)) })
            // With four lanes the webcam is not drawn into the leader arm's lane, where it would read as one of its steps.
            let leader = l.node(461)!.lane
            if lanes == 4 { #expect(l.node(463)!.lane != leader) }
            #expect(l.node(458)!.lane == leader && l.node(460)!.lane == leader)
            // No across run spans more than two lanes: a longer one would read as a rule across the sheet.
            #expect(l.wires.allSatisfy { $0.route == .port || abs($0.toLane - $0.fromLane) <= TrunkLayout.maxAcross })
            // No After line carries an ellipsis or names more than two steps.
            for n in l.nodes { #expect(!(n.meta ?? "").contains("…"), "\(n.id): \(n.meta ?? "")") }
            #expect(l.laneLabels.map(\.text) == ["Leader arm"])
        }
        let small = TrunkLayout(steps: Self.robotArm, maxLanes: lanes)
        Self.assertSound(small)
        #expect(Self.passedSteps(small).isEmpty && Self.sharedRuns(small).isEmpty)
    }

    @Test func aRealProjectAtFourLanesLeavesOneLinkToItsAfterLine() {
        let l = TrunkLayout(steps: Self.armBuild)
        #expect(l.laneCount == 4)
        // The follower servos sit three lanes from the step that uses them: left to its After line. Every other link is drawn.
        #expect(l.wires.filter { $0.route == .port }.map(\.id) == ["452-455"])
        #expect(l.node(455)?.meta == "After the follower servos and buying power supplies")
        #expect(Self.crossings(l) <= 2)
        #expect(l.wires.count == 17)
        let under = TrunkLayout(steps: Self.armBuildUnderWay)
        #expect(under.node(450)?.isCompressed == true && under.node(451)?.state == .doingNow)
        #expect(under.wires.filter { $0.route == .port }.allSatisfy { !$0.done }, "a done step needs no port")
    }

    /// The same with the follower arm parts done too.
    static var armBuildFurther: [ProjectStep] {
        armBuildUnderWay.map { step in
            var s = step
            if s.id == 451 { s.status = .done }
            return s
        }
    }

    @Test(arguments: [2, 3, 4])
    func startingOrFinishingAStepMovesNoOtherStepSideways(lanes: Int) {
        let states = [Self.armBuild, Self.armBuildUnderWay, Self.armBuildFurther]
        let lanesOf = states.map { steps in
            Dictionary(uniqueKeysWithValues: TrunkLayout(steps: steps, maxLanes: lanes).nodes.map { ($0.id, $0.lane) })
        }
        #expect(lanesOf[0] == lanesOf[1])
        #expect(lanesOf[1] == lanesOf[2])
    }

    @Test(arguments: [3, 4])
    func stepsThatCanStartSitInTheFirstRows(lanes: Int) {
        // Five steps wait on nothing; at most `lanes` fit the first open row. The rest take the next free row in their lane,
        // never one picked to sit beside the step that uses them.
        let l = TrunkLayout(steps: Self.armBuild, maxLanes: lanes)
        let roots = l.nodes.filter { $0.state == .canStart }
        #expect(roots.count == 5)
        #expect(roots.filter { $0.row == 0 }.count == lanes)
        #expect(l.node(463)!.row < l.node(464)!.row - 1, "the webcam is not sunk beside recording demos")
        let under = TrunkLayout(steps: Self.armBuildUnderWay, maxLanes: lanes)
        #expect(under.node(463)!.row < under.node(464)!.row - 1)
        #expect(l.rowCount == 8, "the 16 steps fit in the trunk's own eight rows")
    }

    @Test func aRealProjectsAfterLinesAreShortAndNameWhatCanStartFirst() {
        let l = TrunkLayout(steps: Self.armBuild)
        #expect(l.node(454)?.meta == "After the servo control boards")
        #expect(l.node(455)?.meta == "After the follower servos and buying power supplies", "453 is implied by 454, so it is not named")
        #expect(l.node(460)?.meta == "After the leader servos and buying power supplies")
        #expect(l.node(456)?.meta == "After the follower arm parts and the follower servo IDs")
        #expect(l.node(462)?.meta == "After the leader arm and installing LeRobot")
        #expect(l.node(464)?.meta == "After getting a webcam and teleoperating")
        #expect(l.node(465)?.meta == "After recording demos")
        #expect(l.node(456)?.shortMeta == "After the follower arm parts and the follower servo IDs", "two names are never cut to one")
        #expect(l.node(465)?.shortMeta == "After recording demos")
        let titles = Self.armBuild.map { TrunkLayout.shortTitle($0.title) }
        #expect(titles.prefix(6) == ["the Lego test piece", "the follower arm parts", "the follower servos", "the servo control boards",
                                     "buying power supplies", "the follower servo IDs"])
        #expect(TrunkLayout.shortTitle("Order 6 leader servos from Feetech (1 / 2 / 3 gear split)") == "the leader servos")
        #expect(TrunkLayout.shortTitle("Install LeRobot and calibrate the follower") == "installing LeRobot")
        #expect(TrunkLayout.shortTitle("Record demos of one simple task") == "recording demos")
        #expect(TrunkLayout.shortTitle("Get a webcam for recording demos") == "getting a webcam")
        #expect(TrunkLayout.shortTitle("Teleoperate: follower copies the leader") == "teleoperating")
        #expect(titles.allSatisfy { !$0.contains("…") && !$0.contains("(") && !$0.contains(",") })
    }

    @Test func aChainIsNamedOnlyWhenTheNameAddsSomething() {
        let steps = [
            ProjectStep(id: 1, title: "Goal", sortOrder: 0, after: [2, 4, 6, 10]),
            // The trunk, longer than any side chain.
            ProjectStep(id: 12, title: "Plan it", sortOrder: 10),
            ProjectStep(id: 11, title: "Build it", sortOrder: 11, after: [12]),
            ProjectStep(id: 10, title: "Test it", sortOrder: 12, after: [11]),
            // Two steps sharing "arm": named.
            ProjectStep(id: 3, title: "Order the arm servos", sortOrder: 1),
            ProjectStep(id: 2, title: "Assemble the leader arm", sortOrder: 2, after: [3]),
            // One step: its name would repeat it.
            ProjectStep(id: 4, title: "Design the gripper", sortOrder: 3),
            // Two steps with nothing in common: no name.
            ProjectStep(id: 5, title: "Measure the desk", sortOrder: 4),
            ProjectStep(id: 6, title: "Print the base", sortOrder: 5, after: [5]),
        ]
        let l = TrunkLayout(steps: steps)
        #expect(l.laneLabels.map(\.text) == ["Leader arm"])
        #expect(l.laneLabels.first?.stepIDs == [3, 2])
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
        #expect(TrunkLayout.shortTitle("Pick up a cup and put it down") == "picking up a cup")
        #expect(TrunkLayout.shortTitle("Collect every single receipt and invoice and statement") == "Collect every single receipt")
        #expect(TrunkLayout.shortTitle("Gather every last little scrap of paper") == "Gather every last little scrap")
        #expect(TrunkLayout.shortTitle("Moodboard") == "Moodboard")
        #expect(TrunkLayout.shortTitle("   ") == "")
    }

    @Test func afterTextJoinsWithAnd() {
        #expect(TrunkLayout.afterText(["the wiring"]) == "After the wiring")
        #expect(TrunkLayout.afterText(["a", "b"]) == "After a and b")
        #expect(TrunkLayout.afterText(["a", "b", "c"]) == "After a and 2 more")
        #expect(TrunkLayout.afterText(["the inverse kinematics", "calibrating each servo's range"])
            == "After the inverse kinematics and calibrating each servo's range", "two are always both named; the line wraps")
        #expect(!TrunkLayout.afterText(["a", "b"]).contains("more"))
        #expect(!TrunkLayout.afterText(["a", "b", "c", "d"]).contains("…"))
        #expect(TrunkLayout.stubText(title: "Approve the signage proof", projectName: "Fernhill rebrand")
            == "After the signage proof · Fernhill rebrand")
    }

    @Test func whereItsAtFromASummary() {
        func p(_ status: ProjectStatus = .active, open: Int = 5, done: Int = 3, now: String? = nil, canStart: Int = 0) -> String {
            TrunkLayout.whereItsAt(ProjectSummary(id: 1, name: "X", status: status, openCount: open, doneCount: done, nowTitle: now,
                                                  canStartCount: canStart))
        }
        #expect(p(now: "Wire the servo driver to the Pi", canStart: 2) == "Wiring the servo driver, 2 more can start")
        #expect(TrunkLayout.whereItsAtShort(ProjectSummary(id: 1, name: "X", status: .active, openCount: 5, doneCount: 1,
                                                           nowTitle: "Print the follower arm parts", canStartCount: 5))
            == "Printing the follower arm parts", "a narrow row names only what is in progress")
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
