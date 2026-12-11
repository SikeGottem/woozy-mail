// The step-aside signals that read context rather than speed: a drag from elsewhere, scrolling on the pill, clicks beside it, a misclick, resting on it over a window in use; plus the learned bias. Pure, no AppKit.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ucrt)
import ucrt
#endif
import Foundation

/// What the app knows around one look, beyond the cursor itself.
public struct DodgeContext: Equatable, Sendable {
    public var holds: Set<DodgeHold>
    /// Another app's window lies under the pill. Over the bare desktop only a drag and a fast pass can move it.
    public var somethingUnder: Bool
    /// The front app's own window lies under the pill.
    public var frontmostUnder: Bool
    /// The learned bias, -1 (easier) ... +1 (harder). Only the fast pass and the rest read it.
    public var bias: Double

    public init(holds: Set<DodgeHold> = [], somethingUnder: Bool = true, frontmostUnder: Bool = true, bias: Double = 0) {
        self.holds = holds
        self.somethingUnder = somethingUnder
        self.frontmostUnder = frontmostUnder
        self.bias = bias
    }
}

/// The resting pointer, for the rest signal.
public struct RestFacts: Equatable, Sendable {
    /// When the pointer came onto the collapsed pill, nil when it isn't on it.
    public var onPillSince: TimeInterval?
    /// He clicked since then.
    public var clickedSince: Bool
    /// His last click or scroll in another app.
    public var lastActivityElsewhere: TimeInterval?
    /// The pill has a tooltip up (it only has one when its data is degraded): hovering is reading it, never a rest.
    public var tooltip: Bool

    public init(onPillSince: TimeInterval?, clickedSince: Bool, lastActivityElsewhere: TimeInterval?, tooltip: Bool = false) {
        self.onPillSince = onPillSince
        self.clickedSince = clickedSince
        self.lastActivityElsewhere = lastActivityElsewhere
        self.tooltip = tooltip
    }
}

/// The learned bias: each probable false flee makes the fast pass and the rest harder to trigger, each misclick easier. Bounded.
public enum StepAsideBias {
    public static let range: ClosedRange<Double> = -1...1
    public static let step = 0.2

    public static func clamp(_ bias: Double) -> Double { min(range.upperBound, max(range.lowerBound, bias.isFinite ? bias : 0)) }
    public static func afterFalseFlee(_ bias: Double) -> Double { clamp(bias + step) }
    public static func afterMisclick(_ bias: Double) -> Double { clamp(bias - step) }
}

extension CursorIntent {
    /// The axes the pill may slide along: along each screen edge it sits on (a corner pill has two), or both when it floats free.
    static func axes(pill: CGRect, visible: CGRect, tuning: DodgeTuning) -> [Axis] {
        var axes: [Axis] = []
        if visible.maxY - pill.maxY <= tuning.edgeHug || pill.minY - visible.minY <= tuning.edgeHug { axes.append(.horizontal) }
        if pill.minX - visible.minX <= tuning.edgeHug || visible.maxX - pill.maxX <= tuning.edgeHug { axes.append(.vertical) }
        return axes.isEmpty ? [.horizontal, .vertical] : axes
    }

    /// The smallest slide that leaves `clearance` between the pill and a point (a click, a scroll, a resting pointer). A point beside the
    /// pill only ever pushes it away; one on it can go either way. Inside the visible frame, never more than the pill's size plus the clearance.
    public static func clearOffset(pill: CGRect, visible: CGRect, point: CGPoint, clearance: CGFloat, tuning: DodgeTuning = DodgeTuning()) -> Result<CGVector, StayReason> {
        var lastReason = StayReason.noRoom
        for axis in axes(pill: pill, visible: visible, tuning: tuning) {
            let p = axis == .horizontal ? point.x : point.y
            let low = axis == .horizontal ? pill.minX : pill.minY
            let high = axis == .horizontal ? pill.maxX : pill.maxY
            let roomLow = (axis == .horizontal ? visible.minX : visible.minY) + tuning.screenInset
            let roomHigh = (axis == .horizontal ? visible.maxX : visible.maxY) - tuning.screenInset
            if p + clearance <= low || p - clearance >= high {
                lastReason = .alreadyClear
                continue
            }
            var options: [CGFloat] = []
            // Beside it: only away. On it: either way.
            let up = p + clearance - low
            if p <= high, high + up <= roomHigh { options.append(up) }
            let down = p - clearance - high
            if p >= low, low + down >= roomLow { options.append(down) }
            let size = high - low
            if let best = options.filter({ abs($0) <= size + clearance + 1 }).min(by: { abs($0) < abs($1) }) {
                return .success(axis == .horizontal ? CGVector(dx: best, dy: 0) : CGVector(dx: 0, dy: best))
            }
            lastReason = .noRoom
        }
        return .failure(lastReason)
    }

    /// Distance from a point to a rect, zero inside it.
    static func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }
}

extension PillDodger {
    /// Holds every contextual signal respects. A misclick waits out the close itself, so it leaves out the morph and the close's grace.
    private func blocked(_ context: DodgeContext, ignoring: Set<DodgeHold> = []) -> Bool {
        locked || isAside || !context.holds.subtracting(ignoring).isEmpty
    }

    private mutating func stepClearing(_ point: CGPoint, signal: DodgeSignal, home: CGRect, visible: CGRect, at time: TimeInterval) -> DodgeAction {
        switch CursorIntent.clearOffset(pill: home, visible: visible, point: point, clearance: tuning.pointClearance, tuning: tuning) {
        case .success(let offset):
            var reading = CursorReading(verdict: .passingThrough(offset: offset))
            reading.signal = signal
            return commit(offset, reading, at: time)
        case .failure(let reason):
            var reading = CursorReading(verdict: .stay(reason))
            reading.signal = signal
            lastLook = DodgeLook(reading: reading)
            return .none
        }
    }

    /// 1. A drag that began elsewhere, coming onto the pill or about to: he's carrying something over it. The press-held hold doesn't apply.
    mutating func dragged(_ sample: CursorSample, home: CGRect, visible: CGRect, context: DodgeContext) -> DodgeAction {
        guard !blocked(context, ignoring: [.mouseDown]) else { return .none }
        let reach = home.insetBy(dx: -tuning.dragReach, dy: -tuning.dragReach)
        if reach.contains(sample.point) {
            return stepClearing(sample.point, signal: .drag, home: home, visible: visible, at: sample.time)
        }
        // Heading in: velocity over the last 50 ms of the run.
        guard let older = samples.last(where: { $0.time <= sample.time - 0.05 }) ?? samples.first, sample.time - older.time >= 0.015,
              sample.time - older.time <= 0.2 else { return .none }
        let dt = CGFloat(sample.time - older.time)
        let velocity = CGVector(dx: (sample.point.x - older.point.x) / dt, dy: (sample.point.y - older.point.y) / dt)
        let speed = hypot(velocity.dx, velocity.dy)
        guard speed >= tuning.dragMinSpeed else { return .none }
        let direction = CGVector(dx: velocity.dx / speed, dy: velocity.dy / speed)
        guard let (entry, _) = CursorIntent.rayHits(origin: sample.point, direction: direction, rect: reach), entry >= 0,
              TimeInterval(entry / speed) <= tuning.dragLead else { return .none }
        guard case .success(let offset) = CursorIntent.stepOffset(pill: home, visible: visible, from: sample.point, direction: direction, tuning: tuning) else {
            // Along its edge: it waits until the drag is on it, then clears the point.
            return .none
        }
        var reading = CursorReading(verdict: .passingThrough(offset: offset), speed: speed, timeToEntry: TimeInterval(entry / speed))
        reading.signal = .drag
        return commit(offset, reading, at: sample.time)
    }

    /// 2. A scroll with the pointer on the collapsed pill: the pill does nothing with it, so he's scrolling what's under it.
    public mutating func scrolled(at point: CGPoint, time: TimeInterval, home: CGRect, visible: CGRect, context: DodgeContext) -> DodgeAction {
        guard home.contains(point), context.somethingUnder, !blocked(context) else { return .none }
        return stepClearing(point, signal: .scroll, home: home, visible: visible, at: time)
    }

    /// 3. A click that landed outside the pill (reported after it, never before): right beside it, or the second of two close together
    /// near it. It steps away from the click.
    public mutating func clicked(at point: CGPoint, time: TimeInterval, home: CGRect, visible: CGRect, context: DodgeContext) -> DodgeAction {
        guard !home.contains(point) else { return .none }
        clicks.removeAll { time - $0.time > tuning.clickPairWindow }
        let distance = CursorIntent.distance(point, home)
        let paired = distance <= tuning.clickPairReach && clicks.contains {
            hypot($0.point.x - point.x, $0.point.y - point.y) <= tuning.clickPairDistance && CursorIntent.distance($0.point, home) <= tuning.clickPairReach
        }
        clicks.append(CursorSample(time: time, point: point))
        guard distance <= tuning.besideReach || paired, context.somethingUnder, !blocked(context) else { return .none }
        return stepClearing(point, signal: .besideClick, home: home, visible: visible, at: time)
    }

    /// 4. He clicked the pill open and closed it again within `misclickWindow`, having done nothing: the click was for what's under it.
    /// Taken once the close has settled, so the close's own grace and morph don't hold it.
    public mutating func misclicked(at point: CGPoint, time: TimeInterval, home: CGRect, visible: CGRect, context: DodgeContext) -> DodgeAction {
        guard context.somethingUnder, !blocked(context, ignoring: [.recentInteraction, .animating]) else { return .none }
        let clamped = CGPoint(x: min(max(point.x, home.minX), home.maxX), y: min(max(point.y, home.minY), home.maxY))
        return stepClearing(clamped, signal: .misclick, home: home, visible: visible, at: time)
    }

    /// 6. Resting on the collapsed pill without clicking, over the front app's window, which he has used just now: he's parked on what's
    /// under it. Never over the bare desktop, and never while the pill has a tooltip up.
    public mutating func rested(at point: CGPoint, time: TimeInterval, facts: RestFacts, home: CGRect, visible: CGRect, context: DodgeContext) -> DodgeAction {
        let tuning = self.tuning.biased(by: context.bias)
        guard home.contains(point), let since = facts.onPillSince, time - since >= tuning.restAfter, !facts.clickedSince, !facts.tooltip,
              context.somethingUnder, context.frontmostUnder, let activity = facts.lastActivityElsewhere, time - activity <= tuning.activityWindow,
              !blocked(context) else { return .none }
        return stepClearing(point, signal: .rest, home: home, visible: visible, at: time)
    }
}
