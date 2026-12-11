// Two-finger swipes and sideways scrolls over the calendar: over the time grid the days follow the fingers and stop wherever they are left; over Month and the little month a pure accumulator turns a swipe into one step.
import AppKit
import SwiftUI

/// Adds up the sideways part of one scroll gesture and says, once, which way to step. Swiping content left (fingers moving left)
/// goes forward in time, as in Calendar. Momentum after the fingers lift never steps.
struct SwipeAccumulator {
    enum Phase: Equatable {
        case began, changed, ended, cancelled
        /// A mouse wheel, which has no phases: a pause starts a new gesture.
        case none
    }

    /// How far a trackpad has to travel sideways to step.
    var threshold: CGFloat = 60
    /// How long a mouse wheel has to rest before its next notch counts as a new gesture.
    var gap: TimeInterval = 0.35

    private var total: CGFloat = 0
    private var fired = false
    private var lastTime: TimeInterval?

    /// True when the delta is mostly sideways: the monitor keeps it from the scroll view, which would rubber-band.
    static func isHorizontal(dx: CGFloat, dy: CGFloat) -> Bool { abs(dx) > abs(dy) * 1.5 }

    /// +1 (later) or -1 (earlier) the first time this gesture travels far enough, else nil. `precise` is false for a mouse
    /// wheel, where one notch is enough.
    mutating func feed(dx: CGFloat, dy: CGFloat, phase: Phase, momentum: Bool, time: TimeInterval, precise: Bool = true) -> Int? {
        if momentum { return nil }
        switch phase {
        case .began:
            reset()
        case .ended, .cancelled:
            reset()
            return nil
        case .none:
            if let lastTime, time - lastTime > gap { reset() }
        case .changed:
            break
        }
        lastTime = time
        guard !fired, Self.isHorizontal(dx: dx, dy: dy) else { return nil }
        total += dx
        guard abs(total) >= (precise ? threshold : 0.5) else { return nil }
        fired = true
        return total < 0 ? 1 : -1
    }

    private mutating func reset() {
        total = 0
        fired = false
    }

    /// A point from an event's window (origin bottom left) in SwiftUI's window space (origin top left).
    static func topLeft(_ point: CGPoint, contentHeight: CGFloat) -> CGPoint { CGPoint(x: point.x, y: contentHeight - point.y) }
}

/// Decides, once per gesture, whether a scroll over the time grid moves the days sideways or the hours up and down, and holds
/// to it until the fingers lift and the glide after them has run out. Sideways scrolls come back as points to move the days by.
struct ScrollLock {
    enum Axis { case sideways, upDown }

    /// How far the fingers travel before the gesture is called one way or the other.
    var slop: CGFloat = 3
    /// How many points one notch of a mouse wheel moves the days.
    var notch: CGFloat = 12

    private(set) var axis: Axis?
    private var sumX: CGFloat = 0
    private var sumY: CGFloat = 0

    /// Points to move the days by (negative moves later in time, as the content follows the fingers), or nil when the event
    /// belongs to the hours and should pass through. `precise` is false for a mouse wheel, which has no phases.
    mutating func feed(dx: CGFloat, dy: CGFloat, phase: SwipeAccumulator.Phase, momentum: Bool, precise: Bool = true) -> CGFloat? {
        if !precise && phase == .none && !momentum {
            // A wheel: each notch stands alone.
            axis = nil
            return SwipeAccumulator.isHorizontal(dx: dx, dy: dy) ? dx * notch : nil
        }
        if momentum {
            // The glide after the fingers lift keeps the way the gesture went.
            return axis == .sideways ? dx : nil
        }
        switch phase {
        case .began:
            axis = nil
            sumX = 0
            sumY = 0
        case .ended, .cancelled:
            // The scroll view always hears the end, so it never waits on a gesture it saw begin.
            return nil
        case .changed, .none:
            break
        }
        if axis == nil {
            sumX += dx
            sumY += dy
            guard abs(sumX) + abs(sumY) >= slop else { return nil }
            axis = abs(sumX) > abs(sumY) ? .sideways : .upDown
            return axis == .sideways ? sumX : nil
        }
        return axis == .sideways ? dx : nil
    }
}

/// Watches scroll events in the app's own windows. Over the time grid a sideways scroll moves the days with the fingers; over
/// Month it steps the month, and over the little month it steps that. Up and down scrolling passes through, so the hours still
/// scroll. It never brings a window forward.
@MainActor
final class SwipeMonitor {
    static let shared = SwipeMonitor()
    private var token: Any?
    private weak var model: AppModel?
    private var grid = SwipeAccumulator()
    private var mini = SwipeAccumulator()
    private var lock = ScrollLock()

    func install(model: AppModel) {
        self.model = model
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let model = self.model else { return event }
            return self.handle(event, model: model) ? nil : event
        }
    }

    /// True when the event targets the main calendar window rather than a popover, sheet, panel or secondary window.
    static func isMainCalendarWindow(_ window: NSWindow) -> Bool {
        if window.isSheet || window is NSPanel { return false }
        if NSStringFromClass(type(of: window)).contains("Popover") { return false }
        if window.parent != nil { return false }
        if window.frameAutosaveName == "WoozyMailMain" { return true }
        if NSApp.windows.contains(where: { $0.frameAutosaveName == "WoozyMailMain" }) { return false }
        return window.canBecomeMain && window.title != "Mail Accounts"
    }

    /// True when the event was used and should go no further.
    private func handle(_ event: NSEvent, model: AppModel) -> Bool {
        let calendar = model.calendar
        guard model.mode == .calendar, !calendar.formDirty, !model.commandOpen,
              let window = event.window, Self.isMainCalendarWindow(window),
              let height = window.contentView?.bounds.height else { return false }
        let point = SwipeAccumulator.topLeft(event.locationInWindow, contentHeight: height)
        let overGrid = calendar.swipeArea.contains(point)
        let overMini = calendar.miniMonthArea.contains(point)
        guard overGrid || overMini else { return false }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let phase = Self.phase(of: event)
        let momentum = event.momentumPhase != []
        if overGrid, calendar.scrollsSideways {
            // The days follow the fingers. No animation: each event is already one small move.
            guard let points = lock.feed(dx: dx, dy: dy, phase: phase, momentum: momentum, precise: event.hasPreciseScrollingDeltas) else { return false }
            if calendar.dayWidth > 1, points != 0 {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { calendar.scroll(days: Double(-points / calendar.dayWidth)) }
            }
            return true
        }
        let step: Int?
        if overGrid {
            step = grid.feed(dx: dx, dy: dy, phase: phase, momentum: momentum, time: event.timestamp, precise: event.hasPreciseScrollingDeltas)
        } else {
            step = mini.feed(dx: dx, dy: dy, phase: phase, momentum: momentum, time: event.timestamp, precise: event.hasPreciseScrollingDeltas)
        }
        if let step {
            if overGrid { calendar.step(step) } else { calendar.stepMonth(step) }
        }
        return SwipeAccumulator.isHorizontal(dx: dx, dy: dy)
    }

    private static func phase(of event: NSEvent) -> SwipeAccumulator.Phase {
        let phase = event.phase
        if phase.contains(.began) || phase.contains(.mayBegin) { return .began }
        if phase.contains(.ended) { return .ended }
        if phase.contains(.cancelled) { return .cancelled }
        if phase.contains(.changed) || phase.contains(.stationary) { return .changed }
        return .none
    }
}
