// Tests the pill's step-aside reading on synthetic cursor traces: pass-throughs step, reaches stay, every hold, the chase lock, edge clamping and the trip home.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ucrt)
import ucrt
#endif
import XCTest
@testable import WoozyTodoCore

final class CursorIntentTests: XCTestCase {
    /// A 1440 x 875 visible frame with the pill at its usual top-right place, 12 pt in.
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let pill = CGRect(x: 1228, y: 819, width: 200, height: 44)
    private let dt = 0.008

    // MARK: Traces

    /// Positions every 8 ms from a function of time since the start.
    private func trace(from t0: TimeInterval = 100, duration: TimeInterval, _ position: (TimeInterval) -> CGPoint) -> [CursorSample] {
        stride(from: 0.0, through: duration + 1e-9, by: dt).map { CursorSample(time: t0 + $0, point: position($0)) }
    }

    private func constant(from start: CGPoint, velocity: CGVector, duration: TimeInterval, t0: TimeInterval = 100) -> [CursorSample] {
        trace(from: t0, duration: duration) { t in
            let dtCG = CGFloat(t)
            return CGPoint(x: start.x + velocity.dx * dtCG, y: start.y + velocity.dy * dtCG)
        }
    }

    /// A human-like reach: the minimum-jerk profile, accelerating to a peak halfway and braking all the way to the target.
    private func reach(from start: CGPoint, to end: CGPoint, duration: TimeInterval, t0: TimeInterval = 100) -> [CursorSample] {
        let samples = trace(from: t0, duration: duration) { t in
            let s = t / duration
            let s3 = s * s * s
            let f = CGFloat(s3 * (10.0 + s * (-15.0 + 6.0 * s)))
            return CGPoint(x: start.x + (end.x - start.x) * f, y: start.y + (end.y - start.y) * f)
        }
        // Then it rests there for half a second, with the odd jitter sample.
        let rest = stride(from: dt, through: 0.5, by: dt).map { CursorSample(time: t0 + duration + $0, point: end) }
        return samples + rest
    }

    /// Straight up at `speed`, then braking at `deceleration` from `brakeAt` until it stops.
    private func brakes(x: CGFloat, fromY: CGFloat, speed: CGFloat, brakeAt: CGFloat, deceleration: CGFloat) -> [CursorSample] {
        let cruise = TimeInterval((brakeAt - fromY) / speed)
        let stop = TimeInterval(speed / deceleration)
        return trace(duration: cruise + stop + 0.3) { t in
            if t <= cruise { return CGPoint(x: x, y: fromY + speed * CGFloat(t)) }
            let b = CGFloat(min(t - cruise, stop))
            return CGPoint(x: x, y: brakeAt + speed * b - deceleration * b * b / 2)
        }
    }

    private struct Run {
        var steps: [(sample: CursorSample, offset: CGVector)] = []
        var returns: [TimeInterval] = []
    }

    @discardableResult
    private func feed(_ dodger: inout PillDodger, _ samples: [CursorSample], home: CGRect? = nil, visible: CGRect? = nil,
                      holds: Set<DodgeHold> = []) -> Run {
        var run = Run()
        for sample in samples {
            switch dodger.observe(sample, home: home ?? pill, visible: visible ?? self.visible, holds: holds) {
            case .stepAside(let offset, _): run.steps.append((sample, offset))
            case .returnHome: run.returns.append(sample.time)
            case .none: break
            }
        }
        return run
    }

    /// The pass-through every guard test uses: thrown from the bottom of the screen up to the menu bar, through the pill.
    private var throwToMenuBar: [CursorSample] { constant(from: CGPoint(x: 1300, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43) }

    // MARK: Pass-through

    func testFastStraightPassThroughStepsAsideBeforeArriving() throws {
        var dodger = PillDodger()
        let run = feed(&dodger, throwToMenuBar)
        XCTAssertEqual(run.steps.count, 1)
        let step = try XCTUnwrap(run.steps.first)
        XCTAssertFalse(pill.contains(step.sample.point), "it decides before the pointer arrives")
        XCTAssertLessThan(step.sample.point.y, pill.minY - 6)
        // Sideways along the top edge, and only as far as clears the path.
        XCTAssertEqual(step.offset.dy, 0)
        let moved = pill.offsetBy(dx: step.offset.dx, dy: step.offset.dy)
        XCTAssertLessThanOrEqual(moved.maxX, 1300 - dodger.tuning.clearance + 0.5)
        XCTAssertLessThanOrEqual(abs(step.offset.dx), pill.width + 2 * dodger.tuning.pathMargin + dodger.tuning.clearance + 1)
        XCTAssertTrue(visible.insetBy(dx: 12, dy: 12).contains(moved))
        XCTAssertTrue(dodger.isAside)
    }

    func testPassThroughDecidesWithTheSpringMostlyAhead() throws {
        // It decides inside the lead, never earlier, so a reach always has the chance to show its braking first.
        var dodger = PillDodger()
        let step = try XCTUnwrap(feed(&dodger, throwToMenuBar).steps.first)
        let timeToEdge = TimeInterval((pill.minY - dodger.tuning.pathMargin - step.sample.point.y) / 2000)
        XCTAssertLessThanOrEqual(timeToEdge, dodger.tuning.lead)
        XCTAssertGreaterThan(timeToEdge, 0)
    }

    func testReadingNamesItsNumbers() {
        let samples = Array(throwToMenuBar.prefix(while: { $0.point.y < 760 }))
        let reading = CursorIntent.read(samples: samples, travelled: 720, pill: pill, visible: visible)
        guard case .passingThrough = reading.verdict else { return XCTFail("\(reading.verdict)") }
        XCTAssertEqual(reading.speed, 2000, accuracy: 1)
        XCTAssertEqual(reading.deceleration, 0, accuracy: 1)
        XCTAssertNotNil(reading.timeToEntry)
    }

    // MARK: Reaches stay

    func testDeceleratingReachThatStopsOnThePillStays() {
        for duration in [0.25, 0.3, 0.4, 0.5, 0.7, 1.0] {
            for start in [CGPoint(x: 1300, y: 40), CGPoint(x: 600, y: 200), CGPoint(x: 1000, y: 820), CGPoint(x: 1400, y: 300)] {
                var dodger = PillDodger()
                let run = feed(&dodger, reach(from: start, to: CGPoint(x: 1320, y: 841), duration: duration))
                XCTAssertTrue(run.steps.isEmpty, "a reach from \(start) over \(duration) s must never flee")
            }
        }
    }

    func testReachToTheFarEdgeOfThePillStays() {
        // Aimed at the pill's top-right pixel, the farthest it could be going and still want it.
        for duration in [0.3, 0.5] {
            var dodger = PillDodger()
            XCTAssertTrue(feed(&dodger, reach(from: CGPoint(x: 900, y: 60), to: CGPoint(x: 1427, y: 862), duration: duration)).steps.isEmpty)
        }
    }

    func testSlowDriftAcrossStays() {
        var dodger = PillDodger()
        XCTAssertTrue(feed(&dodger, constant(from: CGPoint(x: 1300, y: 300), velocity: CGVector(dx: 0, dy: 600), duration: 1.0)).steps.isEmpty)
        var sideways = PillDodger()
        XCTAssertTrue(feed(&sideways, constant(from: CGPoint(x: 1000, y: 400), velocity: CGVector(dx: 300, dy: 450), duration: 1.2)).steps.isEmpty)
    }

    func testApproachThenStopJustShortStays() {
        for duration in [0.3, 0.45, 0.6] {
            var dodger = PillDodger()
            XCTAssertTrue(feed(&dodger, reach(from: CGPoint(x: 1300, y: 60), to: CGPoint(x: 1300, y: 800), duration: duration)).steps.isEmpty)
        }
    }

    func testFastApproachThatBrakesHardAtTheEndStays() {
        // Full speed until 250 pt out, then a hard stop on the pill.
        var late = PillDodger()
        XCTAssertTrue(feed(&late, brakes(x: 1300, fromY: 0, speed: 2000, brakeAt: 600, deceleration: 8000)).steps.isEmpty)
        // Later and harder: 200 pt out, five times the braking threshold.
        var later = PillDodger()
        let trace = brakes(x: 1300, fromY: 0, speed: 2000, brakeAt: 650, deceleration: 10000)
        let r = feed(&later, trace)
        XCTAssertTrue(r.steps.isEmpty, "\(r.steps.map { $0.sample.point.y })")
    }

    /// Real events: uneven 6 to 17 ms apart, whole points.
    private func roughly(_ position: (TimeInterval) -> CGPoint, duration: TimeInterval, seed: UInt64) -> [CursorSample] {
        var state = seed
        var t = 0.0
        var samples: [CursorSample] = []
        while t <= duration {
            let p = position(t)
            samples.append(CursorSample(time: 100 + t, point: CGPoint(x: p.x.rounded(), y: p.y.rounded())))
            state = state &* 6364136223846793005 &+ 1442695040888963407
            t += 0.006 + 0.011 * Double(state >> 40) / Double(1 << 24)
        }
        return samples
    }

    func testRoughRealWorldSamplingStillTellsThemApart() {
        for seed in UInt64(1)...20 {
            var reach = PillDodger()
            let reachTrace = roughly({ t in
                let s = min(1.0, t / 0.4)
                let s3 = s * s * s
                let f = CGFloat(s3 * (10.0 + s * (-15.0 + 6.0 * s)))
                return CGPoint(x: 900 + 420 * f, y: 60 + 781 * f)
            }, duration: 0.8, seed: seed)
            XCTAssertTrue(feed(&reach, reachTrace).steps.isEmpty, "seed \(seed)")

            var pass = PillDodger()
            let passTrace = roughly({ t in CGPoint(x: 1300, y: 40 + 2000 * t) }, duration: 0.43, seed: seed)
            XCTAssertEqual(feed(&pass, passTrace).steps.count, 1, "seed \(seed)")
        }
    }

    func testCurvingPathStays() {
        // Swinging in on an arc: still being steered.
        var dodger = PillDodger()
        let samples = trace(duration: 0.5) { t in
            let angle = t * 3.0
            return CGPoint(x: 1300.0 - 700.0 * cos(angle), y: 100.0 + 760.0 * sin(angle))
        }
        XCTAssertTrue(feed(&dodger, samples).steps.isEmpty)
    }

    /// v2 changed this rule: real event streams have 50-100 ms holes, so an 80 ms hole is now read across (v1 refused it). A hole longer
    /// than `maxSampleGap` with nothing after it still means the motion isn't known.
    func testAGapInTheSamplesStays() {
        var samples = throwToMenuBar
        // Nothing for 150 ms just before it gets close.
        samples.removeAll { $0.time > 100.18 && $0.time < 100.33 }
        let reading = CursorIntent.read(samples: Array(samples.prefix(while: { $0.time <= 100.34 })), travelled: 700, pill: pill, visible: visible)
        XCTAssertEqual(reading.verdict, .stay(.sampleGap))
    }

    func testAnEightyMillisecondHoleIsReadAcross() {
        var samples = throwToMenuBar
        samples.removeAll { $0.time > 100.25 && $0.time < 100.33 }
        let reading = CursorIntent.read(samples: Array(samples.prefix(while: { $0.time <= 100.34 })), travelled: 700, pill: pill, visible: visible)
        guard case .passingThrough = reading.verdict else { return XCTFail("\(reading.verdict)") }
        XCTAssertEqual(reading.speed, 2000, accuracy: 1)
    }

    func testAShortStrokeStaysEvenAtSpeed() {
        // A quick 300 pt flick that's still at full speed near the pill: too little of the stroke has shown itself.
        let samples = constant(from: CGPoint(x: 1300, y: 520), velocity: CGVector(dx: 0, dy: 2000), duration: 0.12)
        let reading = CursorIntent.read(samples: samples, travelled: 200, pill: pill, visible: visible)
        XCTAssertEqual(reading.verdict, .stay(.earlyInStroke))
    }

    func testPointerRecentlyOnThePillStays() {
        var dodger = PillDodger()
        dodger.pointerOnPill(at: 99.6)
        XCTAssertTrue(feed(&dodger, throwToMenuBar).steps.isEmpty)
    }

    // MARK: Holds

    func testEveryHoldKeepsItStill() {
        for hold in DodgeHold.allCases {
            var dodger = PillDodger()
            XCTAssertTrue(feed(&dodger, throwToMenuBar, holds: [hold]).steps.isEmpty, "\(hold) must hold it")
        }
    }

    func testWhatThePillShowsDecidesWhetherItHoldsItsGround() {
        let needsHim: [PillLine] = [
            PillLine(title: "Check the block", tone: .amber, kind: .alert),
            PillLine(title: "2 approvals", kind: .approvals),
            PillLine(title: "Essay", trailing: "40m late", tone: .amber, kind: .overdue),
            PillLine(title: "Done: Essay", trailing: "Undo", tone: .undo, kind: .doneUndo),
            PillLine(title: "Can't read", kind: .cantRead),
            PillLine(title: "Anything", tone: .amber, kind: .ready),
        ]
        for line in needsHim { XCTAssertEqual(PillDodgePolicy.hold(for: line), .needsAttention, "\(line.kind)") }
        XCTAssertEqual(PillDodgePolicy.hold(for: PillLine(title: "Done: Essay", kind: .doneElsewhere)), .animating)
        XCTAssertEqual(PillDodgePolicy.hold(for: PillLine(title: "Added", kind: .added)), .animating)
        XCTAssertEqual(PillDodgePolicy.hold(for: PillLine(title: "Buy m", kind: .draft)), .capture)
        XCTAssertEqual(PillDodgePolicy.hold(for: nil), .animating)
        for kind in [PillKind.ready, .working, .workingSince, .inEvent, .eventSoon, .lateNight, .allDone, .suggested, .nothing] {
            XCTAssertNil(PillDodgePolicy.hold(for: PillLine(title: "Essay", kind: kind)), "\(kind)")
        }
    }

    func testOnlyMidGestureHoldsKeepItFromComingHome() {
        XCTAssertEqual(Set(DodgeHold.allCases.filter(\.blocksReturn)),
                       [.panelOpen, .capture, .mouseDown, .dragging, .animating, .recentInteraction])
    }

    // MARK: A chase always wins

    func testAChaseAlwaysWins() throws {
        var dodger = PillDodger()
        let first = feed(&dodger, throwToMenuBar)
        let step = try XCTUnwrap(first.steps.first)
        let aside = pill.offsetBy(dx: step.offset.dx, dy: step.offset.dy)
        // He comes after it, fast, straight through where it now stands, again and again.
        var t = 101.0
        for _ in 0..<4 {
            let chase = constant(from: CGPoint(x: aside.midX, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43, t0: t)
            XCTAssertTrue(feed(&dodger, chase).steps.isEmpty)
            t += 0.6
        }
        // And through its home too.
        XCTAssertTrue(feed(&dodger, constant(from: CGPoint(x: 1300, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43, t0: t)).steps.isEmpty)
        XCTAssertTrue(dodger.locked)
    }

    func testTheLockHoldsAfterItComesHomeUntilHeHasBeenAwayAWhile() throws {
        var dodger = PillDodger()
        XCTAssertEqual(feed(&dodger, throwToMenuBar).steps.count, 1)
        // Clear enough for it to come home, but still hanging about it (75 pt off, inside the 90 pt chase zone): home after 2 s, still locked.
        let nearby = CGPoint(x: 1328, y: 744)
        XCTAssertEqual(dodger.idle(now: 101.0, cursor: nearby, home: pill, holds: []), .none)
        XCTAssertEqual(dodger.idle(now: 103.1, cursor: nearby, home: pill, holds: []), .returnHome)
        XCTAssertFalse(dodger.isAside)
        XCTAssertTrue(dodger.locked)
        XCTAssertTrue(feed(&dodger, constant(from: CGPoint(x: 1300, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43, t0: 104)).steps.isEmpty)
        // Away from it for 3 s lets go.
        let far = CGPoint(x: 200, y: 100)
        _ = dodger.idle(now: 105, cursor: far, home: pill, holds: [])
        _ = dodger.idle(now: 107.2, cursor: far, home: pill, holds: [])
        XCTAssertTrue(dodger.locked)
        _ = dodger.idle(now: 107.6, cursor: far, home: pill, holds: [])
        XCTAssertFalse(dodger.locked)
        XCTAssertEqual(feed(&dodger, constant(from: CGPoint(x: 1300, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43, t0: 110)).steps.count, 1)
    }

    func testWorkingOnThatSideOfTheScreenDoesNotKeepItLocked() throws {
        // What happened to him: one step, then the pointer stayed a few hundred points away, and it never stepped again.
        var dodger = PillDodger()
        XCTAssertEqual(feed(&dodger, throwToMenuBar).steps.count, 1)
        let working = CGPoint(x: 1000, y: 600)
        _ = dodger.idle(now: 101.0, cursor: working, home: pill, holds: [])
        XCTAssertEqual(dodger.idle(now: 103.1, cursor: working, home: pill, holds: []), .returnHome)
        _ = dodger.idle(now: 104.5, cursor: working, home: pill, holds: [])
        XCTAssertFalse(dodger.locked, "three seconds clear of the pill is no chase, however near that side of the screen he is")
        XCTAssertEqual(feed(&dodger, constant(from: CGPoint(x: 1300, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43, t0: 110)).steps.count, 1)
    }

    func testTheLockNeverOutlivesEightSecondsAtHome() throws {
        var dodger = PillDodger()
        XCTAssertEqual(feed(&dodger, throwToMenuBar).steps.count, 1)
        let hovering = CGPoint(x: 1328, y: 744)
        _ = dodger.idle(now: 101.0, cursor: hovering, home: pill, holds: [])
        XCTAssertEqual(dodger.idle(now: 103.1, cursor: hovering, home: pill, holds: []), .returnHome)
        // The pointer never leaves, so the three-seconds-clear rule can't be what lets go.
        for step in stride(from: 103.2, through: 110.8, by: 0.4) { _ = dodger.idle(now: step, cursor: hovering, home: pill, holds: []) }
        XCTAssertTrue(dodger.locked, "still inside the chase")
        for step in stride(from: 111.0, through: 112.0, by: 0.4) { _ = dodger.idle(now: step, cursor: hovering, home: pill, holds: []) }
        XCTAssertFalse(dodger.locked, "a chase is over eight seconds after it came home")
    }

    // MARK: Edges

    func testItNeverLeavesTheVisibleFrame() throws {
        // The path runs through the pill's left part, so the short way is right, but there's no room there: it goes left.
        var dodger = PillDodger()
        let run = feed(&dodger, constant(from: CGPoint(x: 1260, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43))
        let step = try XCTUnwrap(run.steps.first)
        XCTAssertLessThan(step.offset.dx, 0)
        XCTAssertTrue(visible.insetBy(dx: 12, dy: 12).contains(pill.offsetBy(dx: step.offset.dx, dy: step.offset.dy)))

        // On the left edge, with the path through its right part, it goes right.
        let left = CGRect(x: 12, y: 819, width: 200, height: 44)
        var other = PillDodger()
        let leftRun = feed(&other, constant(from: CGPoint(x: 40, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43), home: left)
        let leftStep = try XCTUnwrap(leftRun.steps.first)
        XCTAssertGreaterThan(leftStep.offset.dx, 0)
        XCTAssertTrue(visible.insetBy(dx: 12, dy: 12).contains(left.offsetBy(dx: leftStep.offset.dx, dy: 0)))
    }

    func testNoRoomEitherSideStays() {
        // A display barely wider than the pill.
        let narrow = CGRect(x: 0, y: 0, width: 300, height: 875)
        let home = CGRect(x: 50, y: 819, width: 200, height: 44)
        var dodger = PillDodger()
        XCTAssertTrue(feed(&dodger, constant(from: CGPoint(x: 150, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43),
                           home: home, visible: narrow).steps.isEmpty)
        let samples = constant(from: CGPoint(x: 150, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.36)
        XCTAssertEqual(CursorIntent.read(samples: samples, travelled: 720, pill: home, visible: narrow).verdict, .stay(.noRoom))
    }

    func testAPathAlongItsEdgeStays() {
        // Sweeping along the top of the screen through the pill: sliding along the edge can't clear that, so it stays.
        var dodger = PillDodger()
        XCTAssertTrue(feed(&dodger, constant(from: CGPoint(x: 100, y: 841), velocity: CGVector(dx: 2500, dy: 0), duration: 0.6)).steps.isEmpty)
        let samples = constant(from: CGPoint(x: 100, y: 841), velocity: CGVector(dx: 2500, dy: 0), duration: 0.44)
        XCTAssertEqual(CursorIntent.read(samples: samples, travelled: 1100, pill: pill, visible: visible).verdict, .stay(.parallelToEdge))
    }

    func testOnASideEdgeItSlidesUpOrDown() throws {
        let side = CGRect(x: 1228, y: 400, width: 200, height: 44)
        var dodger = PillDodger()
        let run = feed(&dodger, constant(from: CGPoint(x: 200, y: 425), velocity: CGVector(dx: 2500, dy: 0), duration: 0.5), home: side)
        let step = try XCTUnwrap(run.steps.first)
        XCTAssertEqual(step.offset.dx, 0)
        XCTAssertNotEqual(step.offset.dy, 0)
        XCTAssertLessThanOrEqual(abs(step.offset.dy), side.height + 2 * dodger.tuning.pathMargin + dodger.tuning.clearance + 1)
        let moved = side.offsetBy(dx: 0, dy: step.offset.dy)
        XCTAssertTrue(moved.maxY <= 425 - dodger.tuning.clearance + 0.5 || moved.minY >= 425 + dodger.tuning.clearance - 0.5)
    }

    // MARK: Coming home

    func testItComesHomeTwoSecondsAfterThePointerHasGone() {
        var dodger = PillDodger()
        XCTAssertEqual(feed(&dodger, throwToMenuBar).steps.count, 1)
        // Resting where the pill was (on whatever was underneath): it stays aside, however long.
        let underneath = CGPoint(x: 1300, y: 840)
        for t in stride(from: 100.5, through: 110, by: 0.25) {
            XCTAssertEqual(dodger.idle(now: t, cursor: underneath, home: pill, holds: []), .none)
        }
        // Gone: home 2 s later, not before.
        let away = CGPoint(x: 700, y: 300)
        XCTAssertEqual(dodger.idle(now: 110.25, cursor: away, home: pill, holds: []), .none)
        XCTAssertEqual(dodger.idle(now: 112.0, cursor: away, home: pill, holds: []), .none)
        XCTAssertEqual(dodger.idle(now: 112.3, cursor: away, home: pill, holds: []), .returnHome)
        XCTAssertNil(dodger.offset)
    }

    func testItWaitsWhileHeIsUsingItWhereItStands() throws {
        var dodger = PillDodger()
        let step = try XCTUnwrap(feed(&dodger, throwToMenuBar).steps.first)
        let aside = pill.offsetBy(dx: step.offset.dx, dy: 0)
        // Hovering beside it where it stands: no trip home from under him.
        for t in stride(from: 100.5, through: 106, by: 0.25) {
            XCTAssertEqual(dodger.idle(now: t, cursor: CGPoint(x: aside.midX, y: aside.minY - 20), home: pill, holds: []), .none)
        }
        // He clicked it open there: nothing moves while it's open, and the 2 s start again once it closes.
        let away = CGPoint(x: 600, y: 300)
        XCTAssertEqual(dodger.idle(now: 106.5, cursor: away, home: pill, holds: [.panelOpen]), .none)
        XCTAssertEqual(dodger.idle(now: 109.5, cursor: away, home: pill, holds: [.panelOpen]), .none)
        XCTAssertEqual(dodger.idle(now: 110, cursor: away, home: pill, holds: []), .none)
        XCTAssertEqual(dodger.idle(now: 111, cursor: away, home: pill, holds: [.mouseDown]), .none)
        XCTAssertEqual(dodger.idle(now: 111.5, cursor: away, home: pill, holds: []), .none)
        XCTAssertEqual(dodger.idle(now: 113.6, cursor: away, home: pill, holds: []), .returnHome)
    }

    func testTurningItOffSendsItHome() {
        var dodger = PillDodger()
        XCTAssertEqual(feed(&dodger, throwToMenuBar).steps.count, 1)
        XCTAssertEqual(dodger.idle(now: 100.6, cursor: CGPoint(x: 1300, y: 840), home: pill, holds: [.disabled]), .returnHome)
        var reduced = PillDodger()
        XCTAssertEqual(feed(&reduced, throwToMenuBar).steps.count, 1)
        XCTAssertEqual(reduced.idle(now: 100.6, cursor: CGPoint(x: 1300, y: 840), home: pill, holds: [.reduceMotion]), .returnHome)
    }

    func testHomeMovingForgetsTheStep() {
        var dodger = PillDodger()
        XCTAssertEqual(feed(&dodger, throwToMenuBar).steps.count, 1)
        dodger.homeMoved()
        XCTAssertFalse(dodger.isAside)
        XCTAssertTrue(dodger.locked, "a drag doesn't reopen the chase")
    }
}
