// Reads the cursor's recent motion to tell a pointer passing through the pill from one coming for it, and keeps the step-aside state: when to step, how far, when to come home. The other signals (drags, scrolls, clicks, misclicks, rests) are in StepAsideSignals.swift. Pure, no AppKit.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ucrt)
import ucrt
#endif
import Foundation

/// One cursor position in AppKit screen coordinates (y up), with its time in seconds on any monotonic clock.
public struct CursorSample: Equatable, Sendable {
    public var time: TimeInterval
    public var point: CGPoint

    public init(time: TimeInterval, point: CGPoint) {
        self.time = time
        self.point = point
    }
}

/// Every threshold in one place, so they can be tuned from ~/.woozy-todo/pill-dodge.jsonl. Distances are points, times seconds.
public struct DodgeTuning: Equatable, Sendable {
    /// The cursor is only watched inside the pill grown by this much. It has to hold `history` of a fast throw plus `lead` before the edge.
    public var neighbourhood: CGFloat = 480
    /// Slower than this is never a pass-through: a brisk real sweep. Braking and the stroke rule below are what tell a reach apart, not speed.
    /// (v1 had 1400; in real use it never fired.)
    public var minSpeed: CGFloat = 900
    /// The last `recentWindow` must keep at least this share of the speed of the window before. Anything slowing more is aiming, so it stays.
    public var keepRatio: CGFloat = 0.9
    /// Braking harder than this (pt/s²) counts as aiming, however fast it still is.
    public var maxDeceleration: CGFloat = 1500
    /// The two velocity windows: the latest 25 ms against the 60 ms before it. Together they're the history the reading needs. The short
    /// recent window is what catches braking that starts late; at 2000 pt/s it's 50 pt, so a 1 pt rounding is 2%.
    public var recentWindow: TimeInterval = 0.025
    public var earlierWindow: TimeInterval = 0.06
    /// Samples further apart than this split the motion into runs; only the latest run is read. Real event streams have 50-100 ms holes
    /// (the pill's own window takes the events while the pointer crosses it), so v1's 50 ms was too strict.
    public var maxSampleGap: TimeInterval = 0.1
    /// The latest run must span at least this long to give a speed.
    public var minRunSpan: TimeInterval = 0.02
    /// Braking can only be judged with this much motion before the recent window. Without it, only a ballistic throw (below) passes.
    public var minEarlierSpan: TimeInterval = 0.02
    /// Too fast to be aimed at the pill: at this many times (travelled + left to the pill's far side) per second, a smooth reach would
    /// take under 0.2 s end to end (its peak is 1.875 x distance / duration), and a reach for a 44 pt target from that far takes far longer
    /// (Fitts). Such a throw waives the stroke rule. A 0.25 s reach peaks at 7.5x, so it never counts.
    public var ballisticFactor: CGFloat = 9.4
    /// Faster than this is a jump in the samples, not a hand.
    public var maxPlausibleSpeed: CGFloat = 25000
    /// The two windows must point the same way to within this cosine (about 25°). A curving path is still being steered, so it stays.
    public var minDirectionCosine: CGFloat = 0.9
    /// Only decide this close to arriving, so a reach has every chance to show its braking first. The step's spring is ~85% done by then.
    public var lead: TimeInterval = 0.14
    /// The stroke so far must be long against what's left to the pill's far side: what's left is at most this share of what's been
    /// travelled. A reach for the pill is well into its braking by then (past 80% of the way), so a reach shows itself before this lets a
    /// reading through; a pass-through from across the screen still decides ~50 ms before it arrives.
    public var maxRemainingShare: CGFloat = 0.25
    /// A stroke starts again wherever the pointer moved slower than this between two samples.
    public var strokeRestSpeed: CGFloat = 250
    /// The pill counts as this much bigger when sweeping out the band a path crosses.
    public var pathMargin: CGFloat = 6
    /// The pill counts as this much bigger for "heading at it": a 5000 pt/s throw that clears its edge by 2 pt is still a pass over it.
    public var passReach: CGFloat = 24
    /// A projected stop this close past the pill's far side still counts as stopping on it.
    public var stopMargin: CGFloat = 40
    /// Consecutive pass-through readings needed before it steps. One stray reading never moves it.
    public var confirmReadings: Int = 2
    /// Within this of a screen edge the pill is on that edge, and only slides along it.
    public var edgeHug: CGFloat = 40
    /// A path running along the slide axis by more than this share (about 46° off it) can't be cleared by sliding, so it stays.
    public var maxAlongShare: CGFloat = 0.72
    /// Gap left between the cleared path and the pill's near edge.
    public var clearance: CGFloat = 28
    /// The pill never comes nearer the screen's visible edge than this, the stage's own inset.
    public var screenInset: CGFloat = 12
    /// The step's spring response, quick enough to be mostly clear as the pointer arrives, critically damped so it never overshoots.
    public var stepResponse: Double = 0.22
    /// The trip home is slower and calmer: nothing is waiting on it.
    public var returnResponse: Double = 0.5
    // MARK: Signals that can't be a reach (see StepAsideSignals.swift)

    /// A drag that began elsewhere steps once it's this close to the pill, or will be inside it within `dragLead`.
    public var dragReach: CGFloat = 8
    public var dragLead: TimeInterval = 0.3
    public var dragMinSpeed: CGFloat = 120
    /// A click this close outside the pill is beside it.
    public var besideReach: CGFloat = 24
    /// Two clicks this close together, within `clickPairWindow`, and both within `clickPairReach` of the pill: he's working around it.
    public var clickPairDistance: CGFloat = 60
    public var clickPairWindow: TimeInterval = 4
    public var clickPairReach: CGFloat = 60
    /// How far a click, scroll or resting pointer is cleared by: the pill's near edge ends up at least this far from it.
    public var pointClearance: CGFloat = 40
    /// Opened by a click and closed within this, having done nothing: the click was meant for something underneath.
    public var misclickWindow: TimeInterval = 1.5
    /// A misclick steps once the close has settled, this long after it.
    public var misclickSettle: TimeInterval = 0.45
    /// Resting on the collapsed pill this long without clicking, with the front app's window under it, used within `activityWindow`.
    public var restAfter: TimeInterval = 1.2
    public var activityWindow: TimeInterval = 8

    // MARK: Learning

    /// How much the learned bias (-1 easier ... +1 harder) scales the probabilistic signals: up to ±40% on the fast pass's speed floor
    /// and stroke share, and on the rest time. Bounded, so it can never switch them off or make them twitchy.
    public var biasScale: CGFloat = 0.4

    /// The pointer was on the pill this recently: it's his, and it stays.
    public var dwellMemory: TimeInterval = 1.0
    /// It comes home once the pointer has been clear of both its home and where it stands for this long.
    public var returnAfter: TimeInterval = 2
    /// "Clear" for the return: outside home and the stepped-aside pill grown by this much, so it never lands under the pointer or leaves from under it.
    public var returnZone: CGFloat = 60
    /// After a step aside it won't step again until the pointer has been out of the neighbourhood this long. A chase always wins.
    public var chaseReset: TimeInterval = 3
    /// The lock only cares about a pointer this close to the pill. The watching neighbourhood is far wider (a third of a laptop screen),
    /// and measuring the lock against that left it locked for as long as he worked on that side of the screen.
    public var chaseZone: CGFloat = 90
    /// However close the pointer stays, a chase is over this long after the pill came home.
    public var maxLock: TimeInterval = 8
    /// No step for this long after he clicked or dragged the pill (or it closed).
    public var interactionGrace: TimeInterval = 1.5
    /// A click on the pill this soon after a step aside is logged as a probable false flee.
    public var falseFleeWindow: TimeInterval = 3

    public init() {}

    public var history: TimeInterval { recentWindow + earlierWindow }

    /// The fast pass and the rest, harder for a positive bias (he clicked it after it fled) and easier for a negative one (misclicks).
    public func biased(by bias: Double) -> DodgeTuning {
        let factor = 1 + biasScale * CGFloat(StepAsideBias.clamp(bias))
        var tuning = self
        tuning.minSpeed = minSpeed * factor
        tuning.maxRemainingShare = maxRemainingShare / factor
        tuning.restAfter = restAfter * Double(factor)
        return tuning
    }
}

/// Why the pill won't move right now. Any one is enough.
public enum DodgeHold: String, CaseIterable, Sendable {
    /// The `stepsAsideFromCursor` default is off, or this is a test instance.
    case disabled
    /// Reduce Motion: it never steps aside at all.
    case reduceMotion = "reduce_motion"
    case panelOpen = "panel_open"
    /// The capture field has the keyboard or text in it.
    case capture
    case mouseDown = "mouse_down"
    /// The pill, or a row, is being dragged or pressed.
    case dragging
    /// The open/close morph, a "Done: X" moment, a pill swap, or a fullscreen hide.
    case animating
    /// He clicked, dragged or closed it within `interactionGrace`.
    case recentInteraction = "recent_interaction"
    /// The pill is showing something that needs him: amber, approvals, overdue, Undo.
    case needsAttention = "needs_attention"

    /// Holds that also keep a stepped-aside pill where it is, rather than bringing it home under him mid-gesture.
    public var blocksReturn: Bool {
        switch self {
        case .panelOpen, .capture, .mouseDown, .dragging, .animating, .recentInteraction: true
        case .disabled, .reduceMotion, .needsAttention: false
        }
    }
}

public enum CursorVerdict: Equatable, Sendable {
    case passingThrough(offset: CGVector)
    case stay(StayReason)
}

public enum StayReason: String, Equatable, Sendable, Error {
    case tooFewSamples = "too_few_samples"
    case sampleGap = "sample_gap"
    case inside
    case slow
    case decelerating
    case turning
    case notHeadingAtPill = "not_heading_at_pill"
    case tooEarly = "too_early"
    case earlyInStroke = "early_in_stroke"
    case stopsOnPill = "stops_on_pill"
    case parallelToEdge = "parallel_to_edge"
    case noRoom = "no_room"
    /// Not ballistic, and too little motion before the recent window to know whether it's braking.
    case unknownBraking = "unknown_braking"
    case implausibleSpeed = "implausible_speed"
    /// The point to clear is already clear of the pill.
    case alreadyClear = "already_clear"
}

/// Which signal made the pill step aside. The raw values are the log's `signal`.
public enum DodgeSignal: String, Equatable, Sendable, CaseIterable {
    case fastPass = "fast_pass"
    case drag
    case scroll
    case besideClick = "beside_click"
    case misclick
    case rest
}

/// What one look at the cursor found. The numbers go in the log so the thresholds can be tuned.
public struct CursorReading: Equatable, Sendable {
    public var verdict: CursorVerdict
    public var speed: CGFloat = 0
    public var earlierSpeed: CGFloat = 0
    public var deceleration: CGFloat = 0
    public var timeToEntry: TimeInterval?
    public var travelled: CGFloat = 0
    public var signal: DodgeSignal = .fastPass
    /// The throw was too fast to be aimed, so the stroke rule was waived.
    public var ballistic = false
}

public enum CursorIntent {
    /// Linear interpolation of the cursor's position at `time`, inside the samples' span.
    static func position(at time: TimeInterval, in samples: [CursorSample]) -> CGPoint? {
        guard let first = samples.first, let last = samples.last, time >= first.time - 1e-9, time <= last.time + 1e-9 else { return nil }
        if samples.count == 1 { return first.point }
        for index in 1..<samples.count where samples[index].time >= time {
            let a = samples[index - 1], b = samples[index]
            let span = b.time - a.time
            guard span > 0 else { return b.point }
            let f = CGFloat((time - a.time) / span)
            return CGPoint(x: a.point.x + (b.point.x - a.point.x) * f, y: a.point.y + (b.point.y - a.point.y) * f)
        }
        return last.point
    }

    /// Reads samples (oldest first, the last one is now) against the pill's frame on its visible screen frame.
    /// `travelled` is how far the pointer has come since its stroke began. Only the latest run of samples (no hole over `maxSampleGap`)
    /// is read: the speed comes from what that run has, and braking is judged when there's enough of it.
    public static func read(samples: [CursorSample], travelled: CGFloat, pill: CGRect, visible: CGRect, tuning: DodgeTuning = DodgeTuning()) -> CursorReading {
        guard let now = samples.last else { return CursorReading(verdict: .stay(.tooFewSamples)) }
        if pill.contains(now.point) { return CursorReading(verdict: .stay(.inside)) }
        var first = samples.count - 1
        while first > 0, samples[first].time - samples[first - 1].time <= tuning.maxSampleGap { first -= 1 }
        let run = Array(samples[first...])
        let span = now.time - run[0].time
        guard run.count >= 2, span >= tuning.minRunSpan - 1e-9 else {
            return CursorReading(verdict: .stay(first > 0 ? .sampleGap : .tooFewSamples))
        }
        let recentSpan = min(tuning.recentWindow, span)
        let split = now.time - recentSpan
        let earlierStart = max(run[0].time, split - tuning.earlierWindow)
        let earlierSpan = split - earlierStart
        guard let middle = position(at: split, in: run), let then = position(at: earlierStart, in: run) else {
            return CursorReading(verdict: .stay(.tooFewSamples))
        }
        let knowsEarlier = earlierSpan >= tuning.minEarlierSpan - 1e-9
        let recent = CGVector(dx: (now.point.x - middle.x) / recentSpan, dy: (now.point.y - middle.y) / recentSpan)
        let earlier = knowsEarlier ? CGVector(dx: (middle.x - then.x) / earlierSpan, dy: (middle.y - then.y) / earlierSpan) : .zero
        let speed = hypot(recent.dx, recent.dy)
        let earlierSpeed = hypot(earlier.dx, earlier.dy)
        let deceleration = knowsEarlier ? (earlierSpeed - speed) / CGFloat((recentSpan + earlierSpan) / 2) : 0
        var reading = CursorReading(verdict: .stay(.slow), speed: speed, earlierSpeed: earlierSpeed, deceleration: deceleration, travelled: travelled)

        guard speed <= tuning.maxPlausibleSpeed else {
            reading.verdict = .stay(.implausibleSpeed)
            return reading
        }
        guard speed >= tuning.minSpeed else { return reading }
        if knowsEarlier, speed < earlierSpeed * tuning.keepRatio || deceleration > tuning.maxDeceleration {
            reading.verdict = .stay(.decelerating)
            return reading
        }
        let direction = CGVector(dx: recent.dx / speed, dy: recent.dy / speed)
        if knowsEarlier, earlierSpeed > 0 {
            let cosine = (direction.dx * earlier.dx + direction.dy * earlier.dy) / earlierSpeed
            if cosine < tuning.minDirectionCosine {
                reading.verdict = .stay(.turning)
                return reading
            }
        }
        // Heading at the pill grown by `passReach` (already inside that margin counts); what's left is measured to the pill's own far side.
        let target = pill.insetBy(dx: -tuning.passReach, dy: -tuning.passReach)
        guard let (near, far) = rayHits(origin: now.point, direction: direction, rect: target) else {
            reading.verdict = .stay(.notHeadingAtPill)
            return reading
        }
        let entry = max(0, near)
        let exit = rayHits(origin: now.point, direction: direction, rect: pill.insetBy(dx: -tuning.pathMargin, dy: -tuning.pathMargin))?.1 ?? far
        let timeToEntry = TimeInterval(entry / speed)
        reading.timeToEntry = timeToEntry
        guard timeToEntry <= tuning.lead else {
            reading.verdict = .stay(.tooEarly)
            return reading
        }
        reading.ballistic = speed >= tuning.ballisticFactor * (travelled + exit)
        if !reading.ballistic {
            guard knowsEarlier else {
                reading.verdict = .stay(.unknownBraking)
                return reading
            }
            guard exit <= tuning.maxRemainingShare * travelled else {
                reading.verdict = .stay(.earlyInStroke)
                return reading
            }
        }
        if deceleration > 0 {
            let stopping = speed * speed / (2 * deceleration)
            if stopping <= exit + tuning.stopMargin {
                reading.verdict = .stay(.stopsOnPill)
                return reading
            }
        }
        switch stepOffset(pill: pill, visible: visible, from: now.point, direction: direction, tuning: tuning) {
        case .success(let offset): reading.verdict = .passingThrough(offset: offset)
        case .failure(let reason): reading.verdict = .stay(reason.reason)
        }
        return reading
    }

    /// Distances along a unit ray to where it enters and leaves the rect, or nil if it misses.
    static func rayHits(origin: CGPoint, direction: CGVector, rect: CGRect) -> (CGFloat, CGFloat)? {
        var near = -CGFloat.infinity, far = CGFloat.infinity
        for (o, d, lo, hi) in [(origin.x, direction.dx, rect.minX, rect.maxX), (origin.y, direction.dy, rect.minY, rect.maxY)] {
            if abs(d) < 1e-9 {
                if o < lo || o > hi { return nil }
                continue
            }
            var t1 = (lo - o) / d, t2 = (hi - o) / d
            if t1 > t2 { swap(&t1, &t2) }
            near = max(near, t1)
            far = min(far, t2)
            if near > far { return nil }
        }
        return far < 0 ? nil : (near, far)
    }

    public enum Axis: Equatable, Sendable { case horizontal, vertical }

    /// The pill slides along the screen edge it sits on: sideways on the top or bottom edge, up or down on a side edge. Floating free, it
    /// slides across the path.
    public static func slideAxis(pill: CGRect, visible: CGRect, direction: CGVector, tuning: DodgeTuning = DodgeTuning()) -> Axis {
        if visible.maxY - pill.maxY <= tuning.edgeHug || pill.minY - visible.minY <= tuning.edgeHug { return .horizontal }
        if pill.minX - visible.minX <= tuning.edgeHug || visible.maxX - pill.maxX <= tuning.edgeHug { return .vertical }
        return abs(direction.dx) > abs(direction.dy) ? .vertical : .horizontal
    }

    struct NoStep: Error { let reason: StayReason }

    /// The smallest slide along the axis that takes the pill off the path, kept inside the visible frame. Never more than the pill's own
    /// width (or height) plus the margins.
    static func stepOffset(pill: CGRect, visible: CGRect, from point: CGPoint, direction: CGVector, tuning: DodgeTuning) -> Result<CGVector, NoStep> {
        let axis = slideAxis(pill: pill, visible: visible, direction: direction, tuning: tuning)
        let along = axis == .horizontal ? direction.dx : direction.dy
        guard abs(along) <= tuning.maxAlongShare else { return .failure(NoStep(reason: .parallelToEdge)) }
        let margin = tuning.pathMargin
        // Where the path runs while it's level with the pill's band: the stretch of the slide axis it sweeps.
        let across = axis == .horizontal ? direction.dy : direction.dx
        let origin = axis == .horizontal ? point.y : point.x
        let start = axis == .horizontal ? point.x : point.y
        let bandLow = (axis == .horizontal ? pill.minY : pill.minX) - margin
        let bandHigh = (axis == .horizontal ? pill.maxY : pill.maxX) + margin
        let t1 = (bandLow - origin) / across, t2 = (bandHigh - origin) / across
        let a = start + along * max(0, min(t1, t2)), b = start + along * max(0, max(t1, t2))
        let low = min(a, b), high = max(a, b)
        let pillLow = axis == .horizontal ? pill.minX : pill.minY
        let pillHigh = axis == .horizontal ? pill.maxX : pill.maxY
        let roomLow = (axis == .horizontal ? visible.minX : visible.minY) + tuning.screenInset
        let roomHigh = (axis == .horizontal ? visible.maxX : visible.maxY) - tuning.screenInset
        var options: [CGFloat] = []
        let up = high + tuning.clearance - pillLow
        if pillHigh + up <= roomHigh { options.append(up) }
        let down = low - tuning.clearance - pillHigh
        if pillLow + down >= roomLow { options.append(down) }
        let size = pillHigh - pillLow
        guard let best = options.filter({ abs($0) <= size + 2 * margin + tuning.clearance + 1 }).min(by: { abs($0) < abs($1) }) else {
            return .failure(NoStep(reason: .noRoom))
        }
        return .success(axis == .horizontal ? CGVector(dx: best, dy: 0) : CGVector(dx: 0, dy: best))
    }
}

/// Which pill readings hold their ground, and which are a moment the pill is in the middle of.
public enum PillDodgePolicy {
    public static func hold(for line: PillLine?) -> DodgeHold? {
        guard let line else { return .animating }
        if line.tone == .amber || line.tone == .undo { return .needsAttention }
        switch line.kind {
        case .alert, .approvals, .overdue, .doneUndo, .cantRead: return .needsAttention
        case .doneElsewhere, .added, .note, .loading: return .animating
        case .draft: return .capture
        case .inEvent, .eventSoon, .working, .workingSince, .ready, .lateNight, .suggested, .allDone, .nothing: return nil
        }
    }
}

/// One look near the pill that didn't have to step: the reading if it got that far, or what stopped it sooner.
public struct DodgeLook: Equatable, Sendable {
    public var reading: CursorReading?
    public var holds: [String] = []
    public var locked = false
    public var wasJustOnPill = false
}

/// What the pill should do after a look.
public enum DodgeAction: Equatable, Sendable {
    case none
    case stepAside(CGVector, CursorReading)
    case returnHome
}

/// The step-aside state: home or aside, the chase lock, and the clocks for coming home and for letting go of the lock.
public struct PillDodger: Sendable {
    public let tuning: DodgeTuning
    /// Where the pill stands relative to home. Nil at home.
    public internal(set) var offset: CGVector?
    public internal(set) var steppedAt: TimeInterval?
    /// What made the latest step.
    public internal(set) var steppedFor: DodgeSignal?
    /// Set by a step aside; cleared when the pointer has been `chaseZone` clear of it for `chaseReset`, or `maxLock` after it came home.
    public internal(set) var locked = false
    var samples: [CursorSample] = []
    var previous: CursorSample?
    var strokeStart: CGPoint?
    var streak = 0
    var lastNear: TimeInterval?
    var lastInside: TimeInterval?
    var clearSince: TimeInterval?
    /// When it was last seen back home while still locked. The lock can't outlive this by more than `maxLock`.
    var cameHomeAt: TimeInterval?
    /// Recent clicks outside the pill, for the pair rule.
    var clicks: [CursorSample] = []

    /// What the latest look near the pill found and what was holding it, for the tuning log. Nil away from the pill.
    public internal(set) var lastLook: DodgeLook?

    public init(tuning: DodgeTuning = DodgeTuning()) { self.tuning = tuning }

    public var isAside: Bool { offset != nil }

    /// Home moved under it (he dragged it, a display changed): forget everything, including the lock's clock but not the lock itself.
    public mutating func homeMoved() {
        offset = nil
        samples = []
        streak = 0
        clearSince = nil
    }

    /// A slide was stopped part way (he clicked it, or the hotkey opened it): it now stands here, off home, and comes home by the usual rule.
    /// A zero offset means it's home after all.
    public mutating func standAside(at offset: CGVector) {
        if abs(offset.dx) < 0.5, abs(offset.dy) < 0.5 {
            self.offset = nil
        } else {
            self.offset = offset
            locked = true
        }
        clearSince = nil
        samples = []
        streak = 0
    }

    /// The pointer is on the pill now. The window takes the events there, so the app says so from its own hover state.
    public mutating func pointerOnPill(at time: TimeInterval) {
        lastInside = time
        lastNear = time
    }

    /// A new cursor position. `home` is the pill's frame at its saved place.
    public mutating func observe(_ sample: CursorSample, home: CGRect, visible: CGRect, holds: Set<DodgeHold>) -> DodgeAction {
        observe(sample, home: home, visible: visible, context: DodgeContext(holds: holds))
    }

    /// A new cursor position, with what the app knows around it. `pressFromElsewhere`: a button is held that went down somewhere
    /// other than the pill, so this is a drag (a window, a file, a selection) and can't be a reach for it.
    public mutating func observe(_ sample: CursorSample, home: CGRect, visible: CGRect, context: DodgeContext,
                                 pressFromElsewhere: Bool = false) -> DodgeAction {
        let holds = context.holds
        let tuning = self.tuning.biased(by: context.bias)
        // The stroke is followed everywhere, at one comparison a sample, so a pass-through from across the screen counts its whole run.
        if let previous, sample.time > previous.time, sample.time - previous.time <= tuning.maxSampleGap,
           hypot(sample.point.x - previous.point.x, sample.point.y - previous.point.y) / CGFloat(sample.time - previous.time) >= tuning.strokeRestSpeed {
            if strokeStart == nil { strokeStart = previous.point }
        } else {
            strokeStart = sample.point
        }
        previous = sample
        if let action = housekeeping(now: sample.time, cursor: sample.point, home: home, holds: holds) { return action }
        if isAside { return .none }
        guard home.insetBy(dx: -tuning.neighbourhood, dy: -tuning.neighbourhood).contains(sample.point) else {
            samples = []
            streak = 0
            lastLook = nil
            return .none
        }
        if let last = samples.last, sample.time <= last.time { samples.removeLast() }
        samples.append(sample)
        let horizon = sample.time - tuning.history - 2 * tuning.maxSampleGap
        if let keep = samples.lastIndex(where: { $0.time <= horizon }) { samples.removeFirst(keep) }
        if home.contains(sample.point), !pressFromElsewhere { lastInside = sample.time }

        if pressFromElsewhere { return dragged(sample, home: home, visible: visible, context: context) }
        guard holds.isEmpty, !locked else {
            streak = 0
            lastLook = DodgeLook(holds: holds.map(\.rawValue).sorted(), locked: locked)
            return .none
        }
        if let inside = lastInside, sample.time - inside < tuning.dwellMemory {
            streak = 0
            lastLook = DodgeLook(wasJustOnPill: true)
            return .none
        }
        let travelled = strokeStart.map { hypot(sample.point.x - $0.x, sample.point.y - $0.y) } ?? 0
        let reading = CursorIntent.read(samples: samples, travelled: travelled, pill: home, visible: visible, tuning: tuning)
        lastLook = DodgeLook(reading: reading)
        guard case .passingThrough(let step) = reading.verdict else {
            streak = 0
            return .none
        }
        streak += 1
        guard streak >= tuning.confirmReadings else { return .none }
        return commit(step, reading, at: sample.time)
    }

    /// Takes the step: it stands aside, locked against stepping again until he's been away a while.
    mutating func commit(_ step: CGVector, _ reading: CursorReading, at time: TimeInterval) -> DodgeAction {
        streak = 0
        offset = step
        steppedAt = time
        steppedFor = reading.signal
        locked = true
        clearSince = nil
        lastNear = time
        return .stepAside(step, reading)
    }

    /// A look with no new motion, from a slow timer while aside: brings it home once the pointer has been clear long enough.
    public mutating func idle(now: TimeInterval, cursor: CGPoint, home: CGRect, holds: Set<DodgeHold>) -> DodgeAction {
        housekeeping(now: now, cursor: cursor, home: home, holds: holds) ?? .none
    }

    private mutating func housekeeping(now: TimeInterval, cursor: CGPoint, home: CGRect, holds: Set<DodgeHold>) -> DodgeAction? {
        let standing = offset.map { home.offsetBy(dx: $0.dx, dy: $0.dy) } ?? home
        // Checked before this look counts as near, so a pointer coming back after a long time away finds the lock already let go.
        if locked, !isAside {
            if let near = lastNear, now - near >= tuning.chaseReset { locked = false }
            if let home = cameHomeAt, now - home >= tuning.maxLock { locked = false }
            if !locked { cameHomeAt = nil }
        }
        let grow = -tuning.chaseZone
        if home.insetBy(dx: grow, dy: grow).contains(cursor) || standing.insetBy(dx: grow, dy: grow).contains(cursor) {
            lastNear = now
        }
        // Home by any road (a return, or a slide he stopped at home): the lock's own clock starts here.
        if isAside { cameHomeAt = nil } else if locked, cameHomeAt == nil { cameHomeAt = now }
        guard isAside else { return nil }
        if holds.contains(where: \.blocksReturn) {
            clearSince = nil
            return nil
        }
        if holds.contains(.disabled) || holds.contains(.reduceMotion) { return comeHome() }
        let zone = -tuning.returnZone
        if home.insetBy(dx: zone, dy: zone).contains(cursor) || standing.insetBy(dx: zone, dy: zone).contains(cursor) {
            clearSince = nil
            return nil
        }
        let since = clearSince ?? now
        clearSince = since
        return now - since >= tuning.returnAfter ? comeHome() : nil
    }

    private mutating func comeHome() -> DodgeAction {
        offset = nil
        clearSince = nil
        samples = []
        streak = 0
        return .returnHome
    }
}
