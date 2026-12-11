// Tests the left-to-right flow: columns, stages, outside cards, pass-throughs, order stability, and that placed wires never cross a card, run along an unrelated wire or end on one.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
import WoozyMailCore

@Suite struct FlowLayoutTests {
    /// The prototype's robot arm.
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

    /// The Arm build sample: 16 steps, long titles, four parallel chains, nothing done.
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

    static func with(_ steps: [ProjectStep], _ status: [Int: StepStatus]) -> [ProjectStep] {
        steps.map { var s = $0; if let next = status[s.id] { s.status = next }; return s }
    }

    /// The Arm build's three sample states: nothing done; one done and one doing; several done.
    static let armStates: [[ProjectStep]] = [
        armBuild,
        with(armBuild, [450: .done, 451: .inProgress]),
        with(armBuild, [450: .done, 451: .done, 452: .done, 453: .done, 454: .done, 455: .done, 459: .inProgress]),
    ]

    static func columns(_ l: FlowLayout) -> [Int: Int] { Dictionary(uniqueKeysWithValues: l.nodes.map { ($0.id, $0.column) }) }

    /// A placed flow at a sheet width, every step card 64 tall and an outside card 40.
    static func place(_ l: FlowLayout, width: CGFloat = 1180, open: Set<String> = [], axis: FlowAxis = .horizontal) -> FlowGeometry {
        FlowGeometry(layout: l, availableWidth: width, axis: axis, openStages: open) { card, _ in card.kind == .outside ? 40 : 64 }
    }

    /// The same checks with the flow running across and running down.
    static func assertCleanBothWays(_ l: FlowLayout, width: CGFloat = 1180, open: Set<String> = [], _ label: String = "") {
        for axis in FlowAxis.allCases { assertClean(l, place(l, width: width, open: open, axis: axis), "\(label) \(axis)") }
    }

    struct Segment {
        var a: CGPoint
        var b: CGPoint
        var vertical: Bool { abs(a.x - b.x) < 0.01 }
        var lo: CGFloat { vertical ? min(a.y, b.y) : min(a.x, b.x) }
        var hi: CGFloat { vertical ? max(a.y, b.y) : max(a.x, b.x) }
        var at: CGFloat { vertical ? a.x : a.y }
        func contains(_ p: CGPoint, inside: Bool) -> Bool {
            let along = vertical ? p.y : p.x, across = vertical ? p.x : p.y
            guard abs(across - at) < 0.5 else { return false }
            return inside ? along > lo + 0.5 && along < hi - 0.5 : along >= lo - 0.5 && along <= hi + 0.5
        }
    }

    static func segments(_ w: FlowGeometry.Wire) -> [Segment] {
        zip(w.points, w.points.dropFirst()).map { Segment(a: $0, b: $1) }
    }

    /// Two wires may share line or meet only when they leave the same card, reach the same card, or ride one bus in a gap.
    static func related(_ a: FlowGeometry.Wire, _ b: FlowGeometry.Wire) -> Bool {
        a.link.from == b.link.from || a.link.to == b.link.to || a.buses.contains { b.buses[$0.key] == $0.value }
    }

    /// Everything a drawing must hold: right angles, no wire through a card, no two unrelated wires on one line, and no wire
    /// ending or turning on another's line (a join that is not one).
    static func assertClean(_ l: FlowLayout, _ g: FlowGeometry, _ label: String = "") {
        let rects = g.frames.values.map { $0.insetBy(dx: 1, dy: 1) }
        for w in g.wires {
            #expect(w.points.first == g.outPort(w.link.from), "\(label) \(w.id) starts at its source's port")
            #expect(w.points.last == g.inPort(w.link.to), "\(label) \(w.id) ends at its target's port")
            for s in segments(w) {
                #expect(abs(s.a.x - s.b.x) < 0.01 || abs(s.a.y - s.b.y) < 0.01, "\(label) \(w.id) has a slanted piece")
                for r in rects {
                    let through = s.vertical
                        ? s.at > r.minX && s.at < r.maxX && s.hi > r.minY && s.lo < r.maxY
                        : s.at > r.minY && s.at < r.maxY && s.hi > r.minX && s.lo < r.maxX
                    #expect(!through, "\(label) \(w.id) runs through a card")
                }
            }
        }
        for (i, a) in g.wires.enumerated() {
            for b in g.wires.dropFirst(i + 1) where !related(a, b) {
                for s in segments(a) {
                    for t in segments(b) where s.vertical == t.vertical && abs(s.at - t.at) < 0.5 {
                        #expect(min(s.hi, t.hi) - max(s.lo, t.lo) <= 0.5, "\(label) \(a.id) and \(b.id) run along one line")
                    }
                }
                for p in a.points { for t in segments(b) { #expect(!t.contains(p, inside: false), "\(label) \(a.id) turns or ends on \(b.id)") } }
                for p in b.points { for s in segments(a) { #expect(!s.contains(p, inside: false), "\(label) \(b.id) turns or ends on \(a.id)") } }
            }
        }
        // Cards in one level never overlap, and keep their gap; no card of one level reaches into the next.
        let down = g.axis == .vertical
        for col in 0..<l.columnCount {
            let fs = l.cards.filter { $0.column == col }.compactMap { g.frame($0.id) }.sorted { down ? $0.minX < $1.minX : $0.minY < $1.minY }
            for (x, y) in zip(fs, fs.dropFirst()) {
                let space = down ? y.minX - x.maxX : y.minY - x.maxY
                #expect(space >= g.metrics.rowGap - 0.5, "\(label) cards in level \(col) crowd")
            }
            for f in fs { #expect((down ? f.maxY : f.maxX) <= g.levelEnd[col] + 0.5 && (down ? f.minY : f.minX) >= g.levelStart[col] - 0.5) }
        }
    }

    // MARK: Columns

    @Test func aChainRunsLeftToRightOnOneLine() {
        let steps = (1...4).map { ProjectStep(id: $0, title: "Step \($0)", sortOrder: $0, after: $0 == 1 ? [] : [$0 - 1]) }
        let l = FlowLayout(steps: steps)
        #expect(Self.columns(l) == [1: 0, 2: 1, 3: 2, 4: 3])
        #expect(l.goalID == 4 && l.cards.allSatisfy { $0.kind == .step })
        for axis in FlowAxis.allCases {
            let g = Self.place(l, axis: axis)
            #expect(g.wires.count == 3)
            #expect(g.wires.allSatisfy { $0.points.count == 2 }, "level ports: every wire is one straight line (\(axis))")
            Self.assertClean(l, g, "\(axis)")
        }
    }

    @Test func columnZeroWaitsOnNothingAndTheGoalIsLast() {
        for steps in Self.armStates {
            let l = FlowLayout(steps: steps)
            let cols = Self.columns(l)
            for n in l.nodes where cols[n.id] == 0 { #expect(n.step.after.isEmpty) }
            #expect(l.goalID == 465 && cols[465] == cols.values.max())
            #expect(cols == [450: 0, 452: 0, 453: 0, 458: 0, 463: 0, 451: 1, 454: 1, 459: 1, 455: 2, 460: 2, 456: 3, 461: 3,
                             457: 4, 462: 5, 464: 6, 465: 7])
        }
    }

    @Test func forkJoinBecomesOneStage() {
        let steps = [
            ProjectStep(id: 1, title: "Plan", sortOrder: 0),
            ProjectStep(id: 2, title: "Draw", sortOrder: 1, after: [1]),
            ProjectStep(id: 3, title: "Write", sortOrder: 2, after: [1]),
            ProjectStep(id: 4, title: "Ship", sortOrder: 3, after: [2, 3]),
        ]
        let l = FlowLayout(steps: steps)
        let stage = l.card(of: 2)!
        #expect(stage.kind == .stage && stage.stepIDs == [2, 3] && stage.id == "stage-2-3")
        #expect(l.card(of: 3)?.id == stage.id)
        #expect(l.links.map(\.id) == ["step-1>stage-2-3", "stage-2-3>step-4"])
        #expect(l.links[0].steps.count == 2, "one card link stands for both step links")
        Self.assertCleanBothWays(l)
    }

    @Test func aStageNeedsTheSameLinksBothWaysAndNeverHoldsTheGoal() {
        // 3 also unlocks 5: not the same dependents as 2.
        let uneven = FlowLayout(steps: [
            ProjectStep(id: 1, title: "A", sortOrder: 0), ProjectStep(id: 2, title: "B", sortOrder: 1, after: [1]),
            ProjectStep(id: 3, title: "C", sortOrder: 2, after: [1]), ProjectStep(id: 4, title: "D", sortOrder: 3, after: [2, 3]),
            ProjectStep(id: 5, title: "E", sortOrder: 4, after: [3]),
        ])
        #expect(uneven.cards.allSatisfy { $0.kind == .step })
        // Two sinks after one step: the goal stays its own card.
        let sinks = FlowLayout(steps: [
            ProjectStep(id: 1, title: "A", sortOrder: 0), ProjectStep(id: 2, title: "B", sortOrder: 1, after: [1]),
            ProjectStep(id: 3, title: "C", sortOrder: 2, after: [1]),
        ])
        #expect(sinks.goalID == 3 && sinks.cards.allSatisfy { $0.kind == .step })
        // Steps with no links at all are not a stage.
        let loose = FlowLayout(steps: (1...3).map { ProjectStep(id: $0, title: "Step \($0)", sortOrder: $0) })
        #expect(loose.cards.allSatisfy { $0.kind == .step })
        // The Arm build has no two steps that share every link.
        #expect(FlowLayout(steps: Self.armBuild).cards.allSatisfy { $0.kind == .step })
    }

    @Test func aLargeStageShowsThreeRowsAndOpensInPlace() {
        var steps = [ProjectStep(id: 1, title: "Pick a theme", status: .done, sortOrder: 0)]
        for i in 2...7 { steps.append(ProjectStep(id: i, title: "Spread \(i)", status: i == 2 ? .done : .todo, sortOrder: i, after: [1])) }
        steps.append(ProjectStep(id: 8, title: "Print it", sortOrder: 8, after: Array(2...7)))
        let l = FlowLayout(steps: steps)
        let stage = l.card(of: 4)!
        #expect(stage.stepIDs == Array(2...7))
        let m = FlowMetrics()
        let shut = StageShape.of(stage, open: false, metrics: m)
        #expect(shut.rows == [2, 3, 4] && shut.toggle == .more(3))
        let open = StageShape.of(stage, open: true, metrics: m)
        #expect(open.rows == Array(2...7) && open.toggle == .fewer)
        let gShut = Self.place(l), gOpen = Self.place(l, open: [stage.id])
        #expect(gOpen.frame(stage.id)!.height - gShut.frame(stage.id)!.height == 3 * m.stageRow)
        Self.assertCleanBothWays(l, open: [stage.id])
        // A stage that is all done folds to its header.
        let done = FlowLayout(steps: Self.with(steps, Dictionary(uniqueKeysWithValues: (2...7).map { ($0, .done) })))
        let folded = StageShape.of(done.card(of: 4)!, open: false, metrics: m)
        #expect(folded.folded && folded.rows.isEmpty)
        #expect(folded.height(m) == m.stageTop * 2 + m.stageHeader, "one line: the header, with its port in the middle")
    }

    @Test func aLinkThatSkipsAColumnPassesBetweenCards() {
        let steps = [
            ProjectStep(id: 1, title: "A", sortOrder: 0), ProjectStep(id: 2, title: "B", sortOrder: 1, after: [1]),
            ProjectStep(id: 3, title: "C", sortOrder: 2, after: [2, 4]), ProjectStep(id: 4, title: "D", sortOrder: 3),
            ProjectStep(id: 5, title: "E", sortOrder: 4, after: [1]), ProjectStep(id: 6, title: "F", sortOrder: 5, after: [5]),
        ]
        let l = FlowLayout(steps: steps)
        #expect(l.columns[1].contains(.pass("step-4>step-3", 1)))
        #expect(Self.place(l).passes["step-4>step-3"]?[1] != nil)
        #expect(Self.place(l, axis: .vertical).passes["step-4>step-3"]?[1] != nil)
        Self.assertCleanBothWays(l)
    }

    @Test func anOutsideTaskIsACardInTheColumnBefore() {
        let steps = [
            ProjectStep(id: 1, title: "Draft the signage", sortOrder: 0, after: [50]),
            ProjectStep(id: 2, title: "Print the signs", sortOrder: 1, after: [1, 51, 52, 50]),
            ProjectStep(id: 3, title: "Measure the wall", sortOrder: 2),
        ]
        let external = [
            ExternalStep(id: 50, title: "Approve the signage proof", status: .todo, projectName: "Fernhill rebrand"),
            ExternalStep(id: 51, title: "Buy card stock", status: .done, projectName: nil),
        ]
        let l = FlowLayout(detail: ProjectDetail(project: ProjectSummary(id: 1, name: "Signs"), steps: steps, external: external))
        #expect(Self.columns(l) == [1: 1, 2: 2, 3: 1], "everything moves right so the outside card has a column before")
        #expect(l.card("outside-50")?.column == 0)
        #expect(l.card("outside-51")?.column == 1, "just before the step that waits on it")
        #expect(l.card("outside-50")?.outside?.projectName == "Fernhill rebrand")
        #expect(l.links.contains { $0.id == "outside-50>step-2" } && l.links.contains { $0.id == "outside-51>step-2" && $0.done })
        #expect(l.node(1)?.state == .waiting && l.node(1)?.waitingText == "After the signage proof")
        #expect(l.node(2)?.waitingText == "After the signage and the signage proof", "inside steps first, outside last; 52 is unknown")
        #expect(l.whereItsAt == "1 step can start")
        #expect(FlowLayout(steps: Array(steps.prefix(2)), external: external).whereItsAt == "Waiting on Fernhill rebrand")
        Self.assertCleanBothWays(l)
        #expect(FlowLayout(steps: [ProjectStep(id: 1, title: "A", after: [51])], external: external).node(1)?.state == .canStart)
    }

    @Test func aLoopAlreadyInTheDataIsLeftOutTheSameWayEveryTime() {
        let steps = [
            ProjectStep(id: 1, title: "A", sortOrder: 0, after: [3]),
            ProjectStep(id: 2, title: "B", sortOrder: 1, after: [1]),
            ProjectStep(id: 3, title: "C", sortOrder: 2, after: [2]),
        ]
        let l = FlowLayout(steps: steps)
        #expect(l.ignoredLinks == [StepLink(task: 2, after: 1)], "from 1 by its links, the one back into the path goes")
        #expect(Self.columns(l) == [2: 0, 3: 1, 1: 2])
        #expect(FlowLayout(steps: steps.reversed()) == l, "the input order changes nothing")
    }

    @Test func impliedLinksAreNotDrawn() {
        let l = FlowLayout(steps: Self.armBuild)
        #expect(l.impliedLinks.contains(StepLink(task: 455, after: 453)))
        #expect(!l.links.contains { $0.id == "step-453>step-455" })
        #expect(l.node(455)?.waitingText == "After the follower servos and buying power supplies", "VoiceOver still hears what it waits on")
        #expect(l.node(464)?.waitingText == "After getting a webcam and teleoperating")
    }

    @Test func emptyAndAllDone() {
        let empty = FlowLayout(steps: [])
        #expect(empty.isEmpty && empty.columns.isEmpty && empty.goalID == nil && empty.whereItsAt == "No steps yet")
        #expect(Self.place(empty).wires.isEmpty)
        let done = FlowLayout(steps: Self.with(Self.armBuild, Dictionary(uniqueKeysWithValues: Self.armBuild.map { ($0.id, .done) })))
        #expect(done.goalID == 465 && done.doneCount == 16 && done.whereItsAt == "All done")
        #expect(done.links.allSatisfy(\.done) && done.cards.allSatisfy { $0.inputDone && $0.isDone })
    }

    @Test func startingOrFinishingAStepReordersNothing() {
        let base = FlowLayout(steps: Self.armBuild)
        let ids = Self.armBuild.filter { !$0.isIdea }.map(\.id)
        for (i, id) in ids.enumerated() {
            for status in [StepStatus.inProgress, .done] {
                var change = [id: status]
                if i > 0 { change[ids[i - 1]] = .done }
                let l = FlowLayout(steps: Self.with(Self.armBuild, change))
                #expect(l.columns == base.columns, "\(id) \(status) moved a card")
                #expect(l.readingOrder == base.readingOrder)
            }
        }
    }

    @Test(arguments: [1000.0, 1180.0, 1500.0])
    func theArmBuildDrawsCleanInEveryState(width: Double) {
        for (i, steps) in Self.armStates.enumerated() {
            let l = FlowLayout(steps: steps)
            for axis in FlowAxis.allCases {
                let g = Self.place(l, width: width, axis: axis)
                #expect(g.wires.count == l.links.count)
                #expect(g.cardWidth >= g.metrics.minCardWidth && g.cardWidth <= g.metrics.maxCardWidth)
                #expect(g.size.width >= width)
                Self.assertClean(l, g, "state \(i) at \(width) \(axis)")
            }
        }
    }

    @Test func theRobotArmAndASmallProjectDrawClean() {
        for steps in [Self.robotArm, Array(Self.robotArm.prefix(4))] {
            let l = FlowLayout(steps: steps)
            Self.assertCleanBothWays(l)
        }
        let robot = FlowLayout(steps: Self.robotArm)
        #expect(robot.goalID == 10 && robot.canStartCount == 2)
        #expect(robot.whereItsAt == "Wiring the servo driver, 2 more can start")
    }

    @Test func readingOrderGoesColumnByColumn() {
        let l = FlowLayout(steps: Self.armBuild)
        let cols = Self.columns(l)
        let order = l.readingOrder
        #expect(Set(order) == Set(cols.keys) && order.count == cols.count)
        #expect(zip(order, order.dropFirst()).allSatisfy { cols[$0]! <= cols[$1]! })
    }

    @Test func aRemovedLinkIsAGhostOnlyWhereItStillRunsLeftToRight() {
        let steps = [
            ProjectStep(id: 1, title: "A", sortOrder: 0), ProjectStep(id: 2, title: "B", sortOrder: 1, after: [1]),
            ProjectStep(id: 3, title: "C", sortOrder: 2, after: [2]), ProjectStep(id: 4, title: "D", sortOrder: 3),
        ]
        let l = FlowLayout(steps: steps, ghosts: [StepLink(task: 4, after: 2), StepLink(task: 2, after: 3)])
        #expect(l.links.filter(\.isGhost).isEmpty, "4 is in column 0, before 2; 3 is after 2")
        let l2 = FlowLayout(steps: steps, ghosts: [StepLink(task: 3, after: 1)])
        #expect(l2.links.filter(\.isGhost).map(\.id) == ["step-1>step-3~"])
        #expect(Self.columns(l2) == [1: 0, 4: 0, 2: 1, 3: 2], "a ghost never moves a card")
        Self.assertCleanBothWays(l2)
    }

    @Test func runningDownRowsAreDepthAndWiresLeaveTheBottomForTheTop() {
        let l = FlowLayout(steps: Self.armStates[1])
        let g = Self.place(l, width: 1180, axis: .vertical)
        let cols = Self.columns(l)
        for n in l.nodes {
            let f = g.frame(n.cardID)!
            #expect(f.minY == g.levelStart[cols[n.id]!], "a row's cards share their top")
            #expect(f.width == g.cardWidth)
        }
        #expect(g.frame("step-465")!.minY == g.levelStart.last, "the goal is in the last row")
        for w in g.wires {
            #expect(w.points.first == CGPoint(x: g.frame(w.link.from)!.midX, y: g.frame(w.link.from)!.maxY))
            #expect(w.points.last == CGPoint(x: g.frame(w.link.to)!.midX, y: g.frame(w.link.to)!.minY))
        }
        // Rows sit a channel gap apart, as columns do across.
        for i in g.levelStart.indices.dropFirst() { #expect(g.levelStart[i] - g.levelEnd[i - 1] >= g.metrics.columnGap) }
        // Five steps wait on nothing, side by side: the card width comes from that row and the sheet, never under the least.
        #expect(g.cardWidth == g.metrics.minCardWidth && g.size.width > 1180, "five cards across a 1180 sheet scroll sideways")
        #expect(Self.place(l, width: 2000, axis: .vertical).cardWidth > g.metrics.minCardWidth)
    }

    @Test func cardsKeepTheirSizeWhicheverWayTheFlowRuns() {
        let l = FlowLayout(steps: Self.armBuild)
        let across = Self.place(l, width: 1500), down = Self.place(l, width: 1500, axis: .vertical)
        for c in l.cards { #expect(across.frame(c.id)!.height == down.frame(c.id)!.height) }
        #expect(Set(across.wires.map(\.id)) == Set(down.wires.map(\.id)))
    }

    @Test func aCardOpensBesideItsStepAndNeverOverTheStepInProgress() {
        let target = CGRect(x: 400, y: 100, width: 260, height: 60)
        let doing = CGRect(x: 728, y: 80, width: 260, height: 60)
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let size = CGSize(width: 320, height: 300)
        let o = FlowGeometry.popoverOrigin(beside: target, size: size, bounds: bounds, bottom: 900, keepClear: [doing], others: [])
        let r = CGRect(origin: o, size: size)
        #expect(!r.intersects(doing) && !r.intersects(target) && bounds.contains(r))
        #expect(r.maxX <= target.minX, "the right is taken by the step in progress, so it opens on the left")
    }
}
