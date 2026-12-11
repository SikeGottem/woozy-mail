// Tests the v2 step-aside signals (drag from elsewhere, scroll on the pill, clicks beside it, a misclick, a realistic fast pass, a rest) each beside its nearest "he wants the pill" case, the learning bounds, and replays of real logged passes.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ucrt)
import ucrt
#endif
import XCTest
@testable import WoozyTodoCore

final class StepAsideSignalTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let pill = CGRect(x: 1228, y: 819, width: 200, height: 44)
    private let under = DodgeContext(somethingUnder: true, frontmostUnder: true)
    private let desktop = DodgeContext(somethingUnder: false, frontmostUnder: false)

    private func line(from start: CGPoint, velocity: CGVector, duration: TimeInterval, dt: TimeInterval = 0.008, t0: TimeInterval = 100) -> [CursorSample] {
        stride(from: 0.0, through: duration + 1e-9, by: dt).map { t in
            let dtCG = CGFloat(t)
            return CursorSample(time: t0 + t, point: CGPoint(x: start.x + velocity.dx * dtCG, y: start.y + velocity.dy * dtCG))
        }
    }

    private func reach(from start: CGPoint, to end: CGPoint, duration: TimeInterval) -> [CursorSample] {
        let moving = stride(from: 0.0, through: duration, by: 0.008).map { t -> CursorSample in
            let s = t / duration
            let s3 = s * s * s
            let f = CGFloat(s3 * (10.0 + s * (-15.0 + 6.0 * s)))
            return CursorSample(time: 100 + t, point: CGPoint(x: start.x + (end.x - start.x) * f, y: start.y + (end.y - start.y) * f))
        }
        return moving + stride(from: 0.008, through: 0.5, by: 0.008).map { CursorSample(time: 100 + duration + $0, point: end) }
    }

    /// Every step, with its signal.
    private func feed(_ dodger: inout PillDodger, _ samples: [CursorSample], home: CGRect? = nil, visible: CGRect? = nil,
                      context: DodgeContext? = nil, drag: Bool = false) -> [(CursorSample, CGVector, CursorReading)] {
        var steps: [(CursorSample, CGVector, CursorReading)] = []
        for sample in samples {
            if case .stepAside(let offset, let reading) = dodger.observe(sample, home: home ?? pill, visible: visible ?? self.visible,
                                                                         context: context ?? under, pressFromElsewhere: drag) {
                steps.append((sample, offset, reading))
            }
        }
        return steps
    }

    private func signal(_ action: DodgeAction) -> DodgeSignal? {
        if case .stepAside(_, let reading) = action { return reading.signal }
        return nil
    }

    private func offset(_ action: DodgeAction) -> CGVector? {
        if case .stepAside(let offset, _) = action { return offset }
        return nil
    }

    // MARK: 1. A drag passing over

    func testADragFromElsewhereHeadingOntoThePillSteps() throws {
        var dodger = PillDodger()
        // Dragging a window up toward the top of the screen at a working pace, button held the whole way.
        let held = DodgeContext(holds: [.mouseDown], somethingUnder: true)
        let steps = feed(&dodger, line(from: CGPoint(x: 1300, y: 500), velocity: CGVector(dx: 0, dy: 500), duration: 0.8), context: held, drag: true)
        XCTAssertEqual(steps.count, 1)
        let (sample, offset, reading) = try XCTUnwrap(steps.first)
        XCTAssertEqual(reading.signal, .drag)
        XCTAssertFalse(pill.contains(sample.point), "it goes before the drag lands on it")
        let moved = pill.offsetBy(dx: offset.dx, dy: offset.dy)
        XCTAssertTrue(moved.maxX <= 1300 - 20 || moved.minX >= 1300 + 20)
        XCTAssertTrue(visible.insetBy(dx: 12, dy: 12).contains(moved))
    }

    func testASlowDragThatArrivesOnThePillSteps() {
        var dodger = PillDodger()
        let steps = feed(&dodger, line(from: CGPoint(x: 1300, y: 790), velocity: CGVector(dx: 0, dy: 40), duration: 1.5),
                         context: DodgeContext(holds: [.mouseDown]), drag: true)
        XCTAssertEqual(steps.first?.2.signal, .drag)
    }

    func testADragOverTheBareDesktopStillSteps() {
        // A file dragged onto the desktop under the pill: the drag needs nothing underneath.
        var dodger = PillDodger()
        let steps = feed(&dodger, line(from: CGPoint(x: 1300, y: 500), velocity: CGVector(dx: 0, dy: 500), duration: 0.8),
                         context: DodgeContext(holds: [.mouseDown], somethingUnder: false, frontmostUnder: false), drag: true)
        XCTAssertEqual(steps.count, 1)
    }

    func testAPressThatBeganOnThePillHolds() {
        // His own drag of the pill (or a press on it) is held by `dragging`, and is never a drag from elsewhere.
        var dodger = PillDodger()
        let samples = line(from: CGPoint(x: 1300, y: 500), velocity: CGVector(dx: 0, dy: 500), duration: 0.8)
        XCTAssertTrue(feed(&dodger, samples, context: DodgeContext(holds: [.mouseDown, .dragging]), drag: true).isEmpty)
        // A button held with no press from elsewhere is still the v1 hold.
        var plain = PillDodger()
        XCTAssertTrue(feed(&plain, samples, context: DodgeContext(holds: [.mouseDown])).isEmpty)
    }

    func testADragHoldsForTheOtherHolds() {
        for hold in [DodgeHold.panelOpen, .capture, .needsAttention, .disabled, .reduceMotion, .animating] {
            var dodger = PillDodger()
            let steps = feed(&dodger, line(from: CGPoint(x: 1300, y: 500), velocity: CGVector(dx: 0, dy: 500), duration: 0.8),
                             context: DodgeContext(holds: [.mouseDown, hold]), drag: true)
            XCTAssertTrue(steps.isEmpty, "\(hold)")
        }
    }

    // MARK: 2. Scrolling on the pill

    func testAScrollOnThePillSteps() throws {
        var dodger = PillDodger()
        let action = dodger.scrolled(at: CGPoint(x: 1300, y: 840), time: 10, home: pill, visible: visible, context: under)
        XCTAssertEqual(signal(action), .scroll)
        let moved = pill.offsetBy(dx: try XCTUnwrap(offset(action)).dx, dy: 0)
        XCTAssertLessThanOrEqual(moved.maxX, 1300 - 40 + 0.5)
    }

    func testAScrollWithThePanelOpenOrOverTheDesktopStays() {
        var open = PillDodger()
        XCTAssertEqual(open.scrolled(at: CGPoint(x: 1300, y: 840), time: 10, home: pill, visible: visible, context: DodgeContext(holds: [.panelOpen])), .none)
        var bare = PillDodger()
        XCTAssertEqual(bare.scrolled(at: CGPoint(x: 1300, y: 840), time: 10, home: pill, visible: visible, context: desktop), .none)
        var off = PillDodger()
        XCTAssertEqual(off.scrolled(at: CGPoint(x: 1000, y: 600), time: 10, home: pill, visible: visible, context: under), .none)
    }

    // MARK: 3. Clicks beside it

    func testAClickJustBelowThePillStepsAwayFromIt() throws {
        var dodger = PillDodger()
        let click = CGPoint(x: 1300, y: 805)
        let action = dodger.clicked(at: click, time: 10, home: pill, visible: visible, context: under)
        XCTAssertEqual(signal(action), .besideClick)
        let moved = pill.offsetBy(dx: try XCTUnwrap(offset(action)).dx, dy: 0)
        XCTAssertGreaterThanOrEqual(CursorIntent.distance(click, moved), 39.5)
    }

    func testAClickBesideItsLeftEndPushesItAwayAlongTheOtherEdge() throws {
        // Right of it is the screen edge, so it can't go away sideways; on the corner it slides down the right edge instead, never over the click.
        var dodger = PillDodger()
        let click = CGPoint(x: 1212, y: 840)
        let action = dodger.clicked(at: click, time: 10, home: pill, visible: visible, context: under)
        let step = try XCTUnwrap(offset(action))
        XCTAssertEqual(step.dx, 0)
        XCTAssertLessThan(step.dy, 0)
        let moved = pill.offsetBy(dx: 0, dy: step.dy)
        XCTAssertGreaterThanOrEqual(CursorIntent.distance(click, moved), 39.5)
    }

    func testTwoClicksCloseTogetherNearItStep() {
        var dodger = PillDodger()
        XCTAssertEqual(dodger.clicked(at: CGPoint(x: 1300, y: 770), time: 10, home: pill, visible: visible, context: under), .none, "49 pt away: not beside")
        XCTAssertEqual(signal(dodger.clicked(at: CGPoint(x: 1320, y: 775), time: 12, home: pill, visible: visible, context: under)), .besideClick)
    }

    func testClicksThatAreNotBesideItStay() {
        var onIt = PillDodger()
        XCTAssertEqual(onIt.clicked(at: CGPoint(x: 1300, y: 840), time: 10, home: pill, visible: visible, context: under), .none, "a click on the pill is his")
        var far = PillDodger()
        XCTAssertEqual(far.clicked(at: CGPoint(x: 1000, y: 600), time: 10, home: pill, visible: visible, context: under), .none)
        XCTAssertEqual(far.clicked(at: CGPoint(x: 1010, y: 610), time: 11, home: pill, visible: visible, context: under), .none, "a pair, but far from the pill")
        var slow = PillDodger()
        XCTAssertEqual(slow.clicked(at: CGPoint(x: 1300, y: 770), time: 10, home: pill, visible: visible, context: under), .none)
        XCTAssertEqual(slow.clicked(at: CGPoint(x: 1320, y: 775), time: 15, home: pill, visible: visible, context: under), .none, "too far apart in time")
        var bare = PillDodger()
        XCTAssertEqual(bare.clicked(at: CGPoint(x: 1300, y: 805), time: 10, home: pill, visible: visible, context: desktop), .none, "the desktop only allows drags and passes")
        var held = PillDodger()
        XCTAssertEqual(held.clicked(at: CGPoint(x: 1300, y: 805), time: 10, home: pill, visible: visible,
                                    context: DodgeContext(holds: [.needsAttention])), .none)
    }

    // MARK: 4. A misclick

    func testAMisclickStepsAfterTheCloseDespiteItsGrace() throws {
        var dodger = PillDodger()
        let action = dodger.misclicked(at: CGPoint(x: 1300, y: 840), time: 10, home: pill, visible: visible,
                                       context: DodgeContext(holds: [.recentInteraction, .animating]))
        XCTAssertEqual(signal(action), .misclick)
        XCTAssertLessThanOrEqual(pill.offsetBy(dx: try XCTUnwrap(offset(action)).dx, dy: 0).maxX, 1300 - 40 + 0.5)
    }

    func testAMisclickStillRespectsTheRealHolds() {
        for hold in [DodgeHold.panelOpen, .capture, .mouseDown, .dragging, .needsAttention, .disabled, .reduceMotion] {
            var dodger = PillDodger()
            XCTAssertEqual(dodger.misclicked(at: CGPoint(x: 1300, y: 840), time: 10, home: pill, visible: visible, context: DodgeContext(holds: [hold])), .none, "\(hold)")
        }
        var bare = PillDodger()
        XCTAssertEqual(bare.misclicked(at: CGPoint(x: 1300, y: 840), time: 10, home: pill, visible: visible, context: desktop), .none)
    }

    // MARK: 5. A fast pass, made realistic

    /// The real pill and display from the log: [1151, 893, 349, 44] top-right on a 1512 x 982 display, visible to 949.
    private let realPill = CGRect(x: 1151, y: 893, width: 349, height: 44)
    private let realVisible = CGRect(x: 0, y: 0, width: 1512, height: 949)

    func testReplayAFiveThousandPointThrowThatClearsTheEdgeByTwoPoints() throws {
        // Logged: ~5000 pt/s, cursor at x 1149 (2 pt left of the pill), heading for the top of the screen, travelled ~440 pt. v1 read
        // not_heading_at_pill. At rest first (no events, so a hole), then 16 ms events up to the top.
        var samples = [CursorSample(time: 99.5, point: CGPoint(x: 1149.3, y: 543))]
        samples += line(from: CGPoint(x: 1149.3, y: 543), velocity: CGVector(dx: 0, dy: 5000), duration: 0.08, dt: 0.016, t0: 100)
        samples.append(CursorSample(time: 100.096, point: CGPoint(x: 1149.3, y: 981.6)))
        var dodger = PillDodger()
        let steps = feed(&dodger, samples, home: realPill, visible: realVisible)
        let step = try XCTUnwrap(steps.first)
        XCTAssertEqual(step.2.signal, .fastPass)
        XCTAssertTrue(step.2.ballistic)
        XCTAssertLessThan(step.0.point.y, realPill.minY, "decided before it got there")
        XCTAssertTrue(realVisible.insetBy(dx: 12, dy: 12).contains(realPill.offsetBy(dx: step.1.dx, dy: step.1.dy)))
    }

    func testReplayTheZeroSpeedSampleGapLine() {
        // Logged: sample_gap at zero speed, cursor at (1242.8, 846.1). A pointer that has only just moved again after a rest.
        var dodger = PillDodger()
        let samples = [CursorSample(time: 100, point: CGPoint(x: 1242.8, y: 846.1)), CursorSample(time: 100.4, point: CGPoint(x: 1242.8, y: 846.1))]
        XCTAssertTrue(feed(&dodger, samples, home: realPill, visible: realVisible).isEmpty)
        XCTAssertEqual(CursorIntent.read(samples: samples, travelled: 0, pill: realPill, visible: realVisible).verdict, .stay(.sampleGap))
    }

    func testAThrowThatMissesByMoreThanTheReachStays() {
        let samples = line(from: CGPoint(x: 1120, y: 543), velocity: CGVector(dx: 0, dy: 5000), duration: 0.064, dt: 0.016)
        var dodger = PillDodger()
        XCTAssertTrue(feed(&dodger, samples, home: realPill, visible: realVisible).isEmpty, "31 pt clear of its edge")
    }

    func testABriskRealSweepSteps() {
        // 1100 pt/s from the bottom of the screen: under v1's floor, over v2's.
        var dodger = PillDodger()
        let steps = feed(&dodger, line(from: CGPoint(x: 1300, y: 40), velocity: CGVector(dx: 0, dy: 1100), duration: 0.8))
        XCTAssertEqual(steps.count, 1)
    }

    func testRealSampleGapsAreToleratedWithinReason() {
        // 16 ms events with a 70 ms hole as it crosses into the neighbourhood.
        var samples = line(from: CGPoint(x: 1300, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43, dt: 0.016)
        samples.removeAll { $0.time > 100.2 && $0.time < 100.27 }
        var dodger = PillDodger()
        XCTAssertEqual(feed(&dodger, samples).count, 1)
    }

    func testBrakingTowardItStillStaysAtRealSpeeds() {
        for duration in [0.35, 0.5, 0.8] {
            var dodger = PillDodger()
            XCTAssertTrue(feed(&dodger, reach(from: CGPoint(x: 1300, y: 40), to: CGPoint(x: 1320, y: 841), duration: duration)).isEmpty, "\(duration)")
        }
    }

    // MARK: 6. Resting on it

    private func facts(since: TimeInterval = 8.7, clicked: Bool = false, activity: TimeInterval? = 7, tooltip: Bool = false) -> RestFacts {
        RestFacts(onPillSince: since, clickedSince: clicked, lastActivityElsewhere: activity, tooltip: tooltip)
    }

    func testRestingOnItOverAWindowInUseSteps() {
        var dodger = PillDodger()
        let action = dodger.rested(at: CGPoint(x: 1300, y: 840), time: 10, facts: facts(), home: pill, visible: visible, context: under)
        XCTAssertEqual(signal(action), .rest)
    }

    func testRestingStaysWithoutTheContext() {
        let point = CGPoint(x: 1300, y: 840)
        var bare = PillDodger()
        XCTAssertEqual(bare.rested(at: point, time: 10, facts: facts(), home: pill, visible: visible, context: desktop), .none, "over the bare desktop")
        var notFront = PillDodger()
        XCTAssertEqual(notFront.rested(at: point, time: 10, facts: facts(), home: pill, visible: visible,
                                       context: DodgeContext(somethingUnder: true, frontmostUnder: false)), .none, "not the front app's window")
        var short = PillDodger()
        XCTAssertEqual(short.rested(at: point, time: 10, facts: facts(since: 9.0), home: pill, visible: visible, context: under), .none, "only 1 s")
        var clicked = PillDodger()
        XCTAssertEqual(clicked.rested(at: point, time: 10, facts: facts(clicked: true), home: pill, visible: visible, context: under), .none,
                       "a slow reach that ends in a click")
        var idle = PillDodger()
        XCTAssertEqual(idle.rested(at: point, time: 10, facts: facts(activity: 1), home: pill, visible: visible, context: under), .none, "nothing used for 9 s")
        var none = PillDodger()
        XCTAssertEqual(none.rested(at: point, time: 10, facts: facts(activity: nil), home: pill, visible: visible, context: under), .none)
        var tip = PillDodger()
        XCTAssertEqual(tip.rested(at: point, time: 10, facts: facts(tooltip: true), home: pill, visible: visible, context: under), .none, "reading its tooltip")
        var held = PillDodger()
        XCTAssertEqual(held.rested(at: point, time: 10, facts: facts(), home: pill, visible: visible,
                                   context: DodgeContext(holds: [.recentInteraction])), .none)
    }

    // MARK: Chase and learning

    func testEverySignalRespectsTheChaseLock() {
        var dodger = PillDodger()
        XCTAssertEqual(signal(dodger.clicked(at: CGPoint(x: 1300, y: 805), time: 10, home: pill, visible: visible, context: under)), .besideClick)
        dodger.homeMoved()
        XCTAssertTrue(dodger.locked)
        XCTAssertEqual(dodger.clicked(at: CGPoint(x: 1300, y: 805), time: 11, home: pill, visible: visible, context: under), .none)
        XCTAssertEqual(dodger.scrolled(at: CGPoint(x: 1300, y: 840), time: 11, home: pill, visible: visible, context: under), .none)
        XCTAssertEqual(dodger.misclicked(at: CGPoint(x: 1300, y: 840), time: 11, home: pill, visible: visible, context: under), .none)
        XCTAssertEqual(dodger.rested(at: CGPoint(x: 1300, y: 840), time: 11, facts: facts(since: 9, activity: 10), home: pill, visible: visible, context: under), .none)
    }

    func testTheBiasIsBounded() {
        var bias = 0.0
        for _ in 0..<50 { bias = StepAsideBias.afterFalseFlee(bias) }
        XCTAssertEqual(bias, 1)
        for _ in 0..<50 { bias = StepAsideBias.afterMisclick(bias) }
        XCTAssertEqual(bias, -1)
        XCTAssertEqual(StepAsideBias.clamp(.nan), 0)
        let tuning = DodgeTuning()
        XCTAssertEqual(tuning.biased(by: 9), tuning.biased(by: 1))
        XCTAssertEqual(tuning.biased(by: 1).minSpeed, 900 * 1.4, accuracy: 0.01)
        XCTAssertEqual(tuning.biased(by: -1).minSpeed, 900 * 0.6, accuracy: 0.01)
        XCTAssertEqual(tuning.biased(by: 1).restAfter, 1.2 * 1.4, accuracy: 0.001)
        XCTAssertEqual(tuning.biased(by: -1).restAfter, 1.2 * 0.6, accuracy: 0.001)
    }

    func testAtItsHardestTheBiasNeverSwitchesTheFastPassOff() {
        var dodger = PillDodger()
        let throwUp = line(from: CGPoint(x: 1300, y: 40), velocity: CGVector(dx: 0, dy: 2000), duration: 0.43)
        XCTAssertEqual(feed(&dodger, throwUp, context: DodgeContext(bias: 1)).count, 1)
    }

    func testAtItsEasiestTheBiasNeverMakesItFleeAReach() {
        for duration in [0.35, 0.5, 0.8, 1.2] {
            var dodger = PillDodger()
            XCTAssertTrue(feed(&dodger, reach(from: CGPoint(x: 1300, y: 40), to: CGPoint(x: 1320, y: 841), duration: duration),
                               context: DodgeContext(bias: -1)).isEmpty, "\(duration)")
        }
    }

    func testTheBiasMovesTheRestButNotTheSureSignals() {
        let point = CGPoint(x: 1300, y: 840)
        var hard = PillDodger()
        XCTAssertEqual(hard.rested(at: point, time: 10, facts: facts(since: 8.5), home: pill, visible: visible,
                                   context: DodgeContext(bias: 1)), .none, "1.5 s is short of 1.68 s")
        var easy = PillDodger()
        XCTAssertEqual(signal(easy.rested(at: point, time: 10, facts: facts(since: 9.2), home: pill, visible: visible,
                                          context: DodgeContext(bias: -1))), .rest, "0.8 s is past 0.72 s")
        var click = PillDodger()
        XCTAssertEqual(signal(click.clicked(at: CGPoint(x: 1300, y: 805), time: 10, home: pill, visible: visible, context: DodgeContext(bias: 1))), .besideClick)
        var drag = PillDodger()
        XCTAssertEqual(feed(&drag, line(from: CGPoint(x: 1300, y: 500), velocity: CGVector(dx: 0, dy: 500), duration: 0.8),
                            context: DodgeContext(holds: [.mouseDown], bias: 1), drag: true).count, 1)
    }
}
