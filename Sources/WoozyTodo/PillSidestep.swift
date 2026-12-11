// Wires the pill's step-aside: gathers every reason to hold still and every bit of context (drags, scrolls, clicks, misclicks, what's under the pill), asks PillDodger, tells the controller where to slide, keeps the learned bias, and logs steps, stays and probable false flees.
import AppKit
import WoozyTodoCore

@MainActor
final class PillSidestep {
    /// The user default that turns stepping aside off. On unless set to false.
    static let defaultsKey = "stepsAsideFromCursor"
    /// The learned bias, -1 (easier) ... +1 (harder), in the same preferences.
    static let biasKey = "stepAsideBias"

    private let model: PanelModel
    private let settings: UserDefaults
    private(set) var dodger: PillDodger
    let log: PillDodgeLog?

    /// Seconds since boot, the same clock as NSEvent.timestamp. Tests set their own.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var buttonsDown: () -> Bool = { NSEvent.pressedMouseButtons != 0 }
    var reduceMotion: () -> Bool = { Motion.reduce }
    /// What lies under the pill: any other app's window, and the front app's. Tests set their own.
    var underneath: (CGRect) -> WindowsUnderPill.Census = { WindowsUnderPill.census(under: $0) }
    /// The pill's only hover affordance is a tooltip, shown while its data is degraded. Tests set their own.
    var hasTooltip: (() -> Bool)?
    /// A test instance sits off screen and never moves on its own.
    var testInstance = false
    /// Where to slide: an offset from home, or nil for home, on a spring with this response.
    var move: ((CGVector?, Double) -> Void)?

    private var lastTouch = -Double.infinity
    private var busyUntil = -Double.infinity
    /// The open/close morph and the anchor check after it are done by now.
    private static let morphSettles: TimeInterval = 0.6

    // Context gathered from the global and local monitors.
    /// A button went down somewhere other than the pill and is still held.
    private(set) var pressFromElsewhere = false
    private var pressPoint: CGPoint = .zero
    private var lastActivityElsewhere: TimeInterval?
    private var onPillSince: TimeInterval?
    private var clickedSinceOnPill = false
    private var pendingMisclick: (point: CGPoint, due: TimeInterval)?

    private var census: (time: TimeInterval, rect: CGRect, value: WindowsUnderPill.Census)?
    /// The window list is read at most this often, and never per mouse move: only for the context signals.
    private static let censusLife: TimeInterval = 0.5
    private var watchers: [DefaultsKeyWatcher] = []

    /// Cached from `settings` and updated synchronously via KVO so global `.mouseMoved` never hits `UserDefaults`.
    private(set) var enabled: Bool
    private(set) var bias: Double

    init(model: PanelModel, settings: UserDefaults, log: PillDodgeLog?, tuning: DodgeTuning = DodgeTuning()) {
        self.model = model
        self.settings = settings
        self.log = log
        self.dodger = PillDodger(tuning: tuning)
        self.enabled = Self.readEnabled(from: settings)
        self.bias = Self.readBias(from: settings)
        self.watchers = [
            DefaultsKeyWatcher(defaults: settings, key: Self.defaultsKey) { [weak self] in
                guard let self else { return }
                self.enabled = Self.readEnabled(from: self.settings)
            },
            DefaultsKeyWatcher(defaults: settings, key: Self.biasKey) { [weak self] in
                guard let self else { return }
                self.bias = Self.readBias(from: self.settings)
            },
        ]
    }

    private static func readEnabled(from settings: UserDefaults) -> Bool {
        settings.object(forKey: defaultsKey) == nil || settings.bool(forKey: defaultsKey)
    }

    private static func readBias(from settings: UserDefaults) -> Double {
        StepAsideBias.clamp(settings.double(forKey: biasKey))
    }

    var isAside: Bool { dodger.isAside }
    var tuning: DodgeTuning { dodger.tuning }
    /// The controller's slow timer runs only while one of these needs time to pass with the pointer still.
    var wantsTicks: Bool { dodger.isAside || pendingMisclick != nil || onPillSince != nil }

    /// Every reason it can't move right now.
    func holds(at time: TimeInterval) -> Set<DodgeHold> {
        var holds: Set<DodgeHold> = []
        if !enabled || testInstance { holds.insert(.disabled) }
        if reduceMotion() { holds.insert(.reduceMotion) }
        if model.form == .panel { holds.insert(.panelOpen) }
        if model.isKey || !model.draft.isEmpty { holds.insert(.capture) }
        if buttonsDown() { holds.insert(.mouseDown) }
        if model.dragging || model.pillPressed || model.rowDrag != nil { holds.insert(.dragging) }
        if time < busyUntil || !model.pillTitleShown || !model.pillTrailingShown || !model.stageVisible { holds.insert(.animating) }
        if time - lastTouch < tuning.interactionGrace { holds.insert(.recentInteraction) }
        if let hold = PillDodgePolicy.hold(for: model.displayedPill) { holds.insert(hold) }
        return holds
    }

    /// The holds, the bias, and (only when asked, as it reads the window list) what's under the pill.
    private func context(at time: TimeInterval, home: CGRect, windows: Bool) -> DodgeContext {
        var context = DodgeContext(holds: holds(at: time), bias: bias)
        if windows {
            let value = windowsUnder(home, at: time)
            context.somethingUnder = value.any
            context.frontmostUnder = value.frontmost
        }
        return context
    }

    private func windowsUnder(_ rect: CGRect, at time: TimeInterval) -> WindowsUnderPill.Census {
        if let census, census.rect == rect, time - census.time >= 0, time - census.time < Self.censusLife { return census.value }
        let value = underneath(rect)
        census = (time, rect, value)
        return value
    }

    private func trackOnPill(at time: TimeInterval) {
        if model.pointerInside, model.form == .pill {
            dodger.pointerOnPill(at: time)
            if onPillSince == nil {
                onPillSince = time
                clickedSinceOnPill = false
            }
        } else {
            onPillSince = nil
        }
    }

    // MARK: Pointer

    /// A pointer move anywhere on screen. `home` is the pill's frame at its saved place, `visible` its display's visible frame.
    func pointer(_ point: CGPoint, at time: TimeInterval, home: CGRect, visible: CGRect) {
        trackOnPill(at: time)
        let sample = CursorSample(time: time, point: point)
        let drag = pressFromElsewhere && buttonsDown()
        let action = dodger.observe(sample, home: home, visible: visible, context: context(at: time, home: home, windows: false), pressFromElsewhere: drag)
        perform(action, home: home, cursor: point, at: time)
        // Right at the pill and it didn't move: one line saying why, at most every second and a half.
        if action == .none, !dodger.isAside, time - lastStayLog >= 1.5, let look = dodger.lastLook,
           home.insetBy(dx: -Self.stayLogReach, dy: -Self.stayLogReach).contains(point) {
            lastStayLog = time
            log?.stayed(look, pill: home, cursor: point)
        }
    }

    private var lastStayLog = -Double.infinity
    /// How close to the pill a pointer has to come for a stay to be worth a line.
    private static let stayLogReach: CGFloat = 50

    /// A look with no motion, from the controller's slow timer: a misclick whose close has settled, a rest on the pill, the trip home.
    func idle(cursor: CGPoint, home: CGRect, visible: CGRect) {
        let time = now()
        trackOnPill(at: time)
        if let pending = pendingMisclick, time >= pending.due {
            pendingMisclick = nil
            let action = dodger.misclicked(at: pending.point, time: time, home: home, visible: visible, context: context(at: time, home: home, windows: true))
            perform(action, home: home, cursor: cursor, at: time)
            if action != .none { return }
        }
        if let since = onPillSince, time - since >= tuning.biased(by: bias).restAfter, !dodger.isAside {
            let facts = RestFacts(onPillSince: since, clickedSince: clickedSinceOnPill, lastActivityElsewhere: lastActivityElsewhere,
                                  tooltip: hasTooltip?() ?? model.pillDegraded)
            let action = dodger.rested(at: cursor, time: time, facts: facts, home: home, visible: visible,
                                       context: context(at: time, home: home, windows: true))
            perform(action, home: home, cursor: cursor, at: time)
            if action != .none { return }
        }
        perform(dodger.idle(now: time, cursor: cursor, home: home, holds: holds(at: time)), home: home, cursor: cursor, at: time)
    }

    /// The v1 timer look, for tests and callers without the visible frame.
    func idle(cursor: CGPoint, home: CGRect) {
        let time = now()
        trackOnPill(at: time)
        perform(dodger.idle(now: time, cursor: cursor, home: home, holds: holds(at: time)), home: home, cursor: cursor, at: time)
    }

    // MARK: Buttons and wheels elsewhere

    /// A press somewhere other than the pill (the global monitor only sees those). Also activity in that app, for the rest signal.
    func pressedElsewhere(at point: CGPoint, time: TimeInterval) {
        pressFromElsewhere = true
        pressPoint = point
        lastActivityElsewhere = time
    }

    /// Distance from a point to a rect, zero inside it.
    private static func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    /// The press elsewhere let go. If it didn't travel, it was a click, judged now that it's done: beside the pill, or one of a pair near it.
    func releasedElsewhere(at point: CGPoint, time: TimeInterval, home: CGRect, visible: CGRect) {
        let wasPress = pressFromElsewhere
        pressFromElsewhere = false
        guard wasPress, hypot(point.x - pressPoint.x, point.y - pressPoint.y) < 4 else { return }
        // Far clicks anywhere on macOS can never trigger beside-click or click-pair, so never invoke WindowServer IPC for them.
        let reach = max(tuning.besideReach, tuning.clickPairReach)
        guard !home.contains(pressPoint), Self.distance(pressPoint, home) <= reach else { return }
        let currentHolds = holds(at: time)
        let canStep = currentHolds.isEmpty && !dodger.locked && !dodger.isAside
        let ctx: DodgeContext
        if canStep {
            let value = windowsUnder(home, at: time)
            ctx = DodgeContext(holds: currentHolds, somethingUnder: value.any, frontmostUnder: value.frontmost, bias: bias)
        } else {
            ctx = DodgeContext(holds: currentHolds, somethingUnder: false, frontmostUnder: false, bias: bias)
        }
        let action = dodger.clicked(at: pressPoint, time: time, home: home, visible: visible, context: ctx)
        perform(action, home: home, cursor: point, at: time)
    }

    func scrolledElsewhere(time: TimeInterval) { lastActivityElsewhere = time }

    /// A scroll that reached the pill's own window while collapsed. The pill does nothing with a scroll, so it's for what's under it.
    func scrolledOnPill(at point: CGPoint, time: TimeInterval, home: CGRect, visible: CGRect) {
        guard model.form == .pill, home.contains(point) else { return }
        let currentHolds = holds(at: time)
        guard currentHolds.isEmpty, !dodger.locked, !dodger.isAside else { return }
        let value = windowsUnder(home, at: time)
        let ctx = DodgeContext(holds: currentHolds, somethingUnder: value.any, frontmostUnder: value.frontmost, bias: bias)
        let action = dodger.scrolled(at: point, time: time, home: home, visible: visible, context: ctx)
        perform(action, home: home, cursor: point, at: time)
    }

    // MARK: Touches

    /// He clicked, dragged, or used the hotkey on it. A click soon after a step aside is logged as a probable false flee, and makes the
    /// probabilistic signals a little harder from then on.
    func touched(via: String?) {
        let time = now()
        lastTouch = time
        clickedSinceOnPill = true
        if let via, let stepped = dodger.steppedAt, dodger.isAside, time - stepped <= tuning.falseFleeWindow {
            log?.falseFlee(via: via, afterSeconds: time - stepped, signal: dodger.steppedFor)
            let next = StepAsideBias.afterFalseFlee(bias)
            bias = next
            settings.set(next, forKey: Self.biasKey)
        }
    }

    /// The pill is opening or closing. A close is also a touch: his pointer is likely still on it.
    func morphed() {
        let time = now()
        busyUntil = time + Self.morphSettles
        lastTouch = time
    }

    /// He clicked it open and closed it again quickly without doing anything: the click was meant for what's under it. It steps once the
    /// close has settled, which overrides the close's grace, and the probabilistic signals get a little easier.
    func misclicked(at point: CGPoint) {
        pendingMisclick = (point, now() + tuning.misclickSettle)
        let next = StepAsideBias.afterMisclick(bias)
        bias = next
        settings.set(next, forKey: Self.biasKey)
        log?.misclick(bias: bias)
    }

    /// He put it somewhere new, or the display changed: wherever it is is home now.
    func homeMoved() {
        dodger.homeMoved()
        pendingMisclick = nil
    }

    /// A slide stopped part way: it stands at this offset from home.
    func stopped(at offset: CGVector) { dodger.standAside(at: offset) }

    private func perform(_ action: DodgeAction, home: CGRect, cursor: CGPoint, at time: TimeInterval) {
        switch action {
        case .none:
            break
        case .stepAside(let offset, let reading):
            log?.step(reading, offset: offset, pill: home, cursor: cursor, kind: model.displayedPill?.kind, bias: bias)
            move?(offset, reduceMotion() ? 0 : tuning.stepResponse)
        case .returnHome:
            if let stepped = dodger.steppedAt { log?.returned(afterSeconds: time - stepped) }
            move?(nil, reduceMotion() ? 0 : tuning.returnResponse)
        }
    }
}

/// What lies under the pill: whether another app's window, and the front app's, overlap it. Reads window owner, layer and bounds only,
/// which needs no Screen Recording permission (titles would; they're never read).
enum WindowsUnderPill {
    struct Census: Equatable {
        /// Some other app's ordinary window overlaps the pill.
        var any: Bool
        /// The front app's own window overlaps it.
        var frontmost: Bool
    }

    /// `rect` is in AppKit screen coordinates (y up). Window bounds come back top-left based, against the primary display.
    static func census(under rect: CGRect) -> Census {
        guard let primaryHeight = NSScreen.screens.first?.frame.height,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return Census(any: false, frontmost: false)
        }
        let flipped = CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
        let own = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var census = Census(any: false, frontmost: false)
        for window in windows {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            let overlap = frame.intersection(flipped)
            // A sliver doesn't count: at least a quarter of the pill's height, across some of its width.
            guard !overlap.isNull, overlap.height >= rect.height / 4, overlap.width >= 12 else { continue }
            census.any = true
            if pid == front { census.frontmost = true }
            if census.frontmost { break }
        }
        return census
    }
}
