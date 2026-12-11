// Owns the stage window: anchored corner, opening and closing, giving the keyboard back, drag and glide, position, fullscreen.
import AppKit
import QuartzCore
import SwiftUI
import WoozyTodoCore

@MainActor
final class PanelController: NSObject {
    let panel = FloatingPanel()
    let model: PanelModel
    let settings: UserDefaults
    /// The current theme, kept in the same preferences, so a test instance's choice stays its own.
    let themes: ThemeStore
    /// Every Settings switch, in the same preferences.
    let preferences: Preferences
    private var hosting: StageHostingView<StageRoot>!
    private var gate: HitGate!
    private var router: KeyRouter!
    private var fullscreen: FullscreenWatcher!

    private enum OpenTrigger { case click, keyboard }
    private var trigger: OpenTrigger = .click
    private var releasing = false
    private var corner: CGPoint = .zero
    private var observers: [NSObjectProtocol] = []
    private var idleTimer: Timer?
    private var pointerLeftAt: Date?
    private var lastCloseAt = Date.distantPast
    private var activity: NSObjectProtocol?
    private var activityEnd: Task<Void, Never>?
    private var anchorSwapCheck: Task<Void, Never>?
    private var hiddenForFullscreen = false
    /// A display change arrived while the stage couldn't move. The next rest honours it.
    private var needsReclamp = false

    // Drag and glide.
    private var dragStartOrigin: CGPoint = .zero
    private var dragSamples: [(time: TimeInterval, point: CGPoint)] = []
    private var glideLink: CADisplayLink?
    private var glideStart: CFTimeInterval = 0
    private var glideFrom: CGPoint = .zero
    private var glideTo: CGPoint = .zero
    private var glideVelocity: CGVector = .zero
    private let glideSpring = Spring(response: Motion.glideResponse, dampingRatio: 1)

    // Stepping aside for a pointer that's going somewhere else. `dodgeHome` is his saved place while it stands aside; nil at home.
    private var sidestep: PillSidestep!
    private var dodgeMonitor: Any?
    private var dodgeButtonsMonitor: Any?
    private var dodgeLocalMonitor: Any?
    /// Where the press on the pill landed, and the open it led to, watched for a misclick.
    private var pillPressPoint: CGPoint = .zero
    private var clickOpen: (at: TimeInterval, point: CGPoint)?
    /// Something was clicked, typed or scrolled in the open panel.
    private var panelTouched = false
    private var dodgeTimer: Timer?
    private var dodgeHome: CGPoint?
    private var slideLink: CADisplayLink?
    private var slideStart: CFTimeInterval = 0
    private var slideFrom: CGPoint = .zero
    private var slideTo: CGPoint = .zero
    private var slideReturning = false
    private var slideSpring = Spring(response: 0.22, dampingRatio: 1)

    /// Keep panel open keeps the key and value it has always had ("keepPanelOpen"), now read and written through the typed preferences.
    var keepOpen: Bool {
        get { preferences.values.keepOpen }
        set { preferences.update { $0.keepOpen = newValue } }
    }

    struct ScreenMetrics: Equatable {
        let uuid: String?
        let frame: CGRect
        let visibleFrame: CGRect
        let isMain: Bool
    }

    private var cachedScreens: [ScreenMetrics] = []
    private var screenProvider: () -> [ScreenMetrics] = PanelController.liveScreens

    /// When a theme's ambient motion may run.
    private(set) var ambientGate: AmbientGate?

    init(model: PanelModel, settings: UserDefaults, screenProvider: (() -> [ScreenMetrics])? = nil) {
        self.model = model
        self.settings = settings
        if let screenProvider { self.screenProvider = screenProvider }
        let preferences = Preferences(defaults: settings)
        self.preferences = preferences
        themes = ThemeStore(preferences: preferences)
        super.init()
        refreshScreenCache()
        model.settings = preferences
        // The model was made before the theme was known: it takes the theme's skeleton now (step 5).
        model.syncStructure()
        // Switching Keep panel open off, from the menu or from Settings, starts the idle close again.
        preferences.onChange { [weak self] old, new in
            if old.keepOpen != new.keepOpen { self?.resetIdle() }
        }
        ambientGate = AmbientGate(window: panel)
        hosting = StageHostingView(rootView: StageRoot(model: model, themes: themes, ambientGate: ambientGate))
        // A new theme can bring new type: the pill's cut and width, and the fit rule, are worked out again in it.
        themes.onChange = { [weak self] _ in self?.model.themeChanged() }
        panel.contentView = hosting
        hosting.onPointerMoved = { [weak self] in
            self?.gate.update()
            // Over the pill the stage takes the moves, so the global monitor goes quiet: these fill the hole in the step-aside's samples.
            self?.pointerMovedOnStage()
        }

        router = KeyRouter(model: model, panel: panel) { [weak self] in self?.leave() }
        panel.keyHandler = { [weak self] event in self?.router.handle(event) ?? false }
        gate = HitGate(panel: panel, model: model, targetRect: { [weak self] in self?.targetRect ?? .null },
                       onClickOutside: { [weak self] in self?.clickedOutside() })
        fullscreen = FullscreenWatcher(panel: panel) { [weak self] covered in self?.fullscreenChanged(covered) }

        model.requestClose = { [weak self] in self?.closeFromAction() }
        model.requestExplicitClose = { [weak self] in self?.closeFromAction(explicit: true) }
        model.requestOpen = { [weak self] in self?.openByClick() }
        model.releaseKeyboard = { [weak self] in self?.releaseKey() }
        model.clearField = { CaptureFieldBox.shared.field.stringValue = "" }
        model.dragHandlers = DragHandlers(
            down: { [weak self] isPill in self?.mouseDown(isPill: isPill) },
            start: { [weak self] in self?.dragStarted() },
            moved: { [weak self] delta in self?.dragMoved(delta) },
            up: { [weak self] isPill, dragged in self?.mouseUp(isPill: isPill, dragged: dragged) })

        sidestep = PillSidestep(model: model, settings: settings, log: PillDodgeLog(url: PillDodgeLog.defaultURL()))
        sidestep.testInstance = runsOffscreen
        sidestep.move = { [weak self] offset, response in self?.slide(to: offset, response: response) }

        placeInitially()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keyChanged(true) }
        })
        observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keyChanged(false) }
        })
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenParametersChanged() }
        })
    }

    func start() {
        panel.orderFrontRegardless()
        gate.start()
        fullscreen.start()
        startSidestep()
        // Launch is always pill unless Keep open is on; even then it never takes the keyboard.
        if keepOpen { setForm(.panel) }
    }

    func stop() {
        fullscreen.stop()
        let center = NotificationCenter.default
        for observer in observers { center.removeObserver(observer) }
        observers.removeAll()
    }

    deinit {
        let center = NotificationCenter.default
        for observer in observers { center.removeObserver(observer) }
    }

    /// Test-only, for the demo runner: a key as the panel's key handler would get it, with nothing sent to the system.
    func pressForTest(_ event: NSEvent) -> Bool { router.handle(event) }

    // MARK: Geometry

    private var targetRect: CGRect {
        StageGeometry.shapeRect(corner: corner, anchor: model.anchor, size: model.targetSize)
    }

    private static func liveScreens() -> [ScreenMetrics] {
        let screens = NSScreen.screens
        let main = NSScreen.main
        return screens.map { screen in
            ScreenMetrics(uuid: Self.uuid(of: screen), frame: screen.frame, visibleFrame: screen.visibleFrame, isMain: screen === main)
        }
    }

    private func refreshScreenCache() {
        cachedScreens = screenProvider()
    }

    private func screen(containing rect: CGRect) -> ScreenMetrics? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return cachedScreens.first { $0.frame.contains(center) }
            ?? cachedScreens.first(where: \.isMain)
            ?? cachedScreens.first
    }

    private var currentScreen: ScreenMetrics? {
        let rect = StageGeometry.shapeRect(corner: corner, anchor: model.anchor, size: CGSize(width: model.pillWidth, height: StageGeometry.pillHeight))
        return screen(containing: rect)
    }

    /// Only ever called at rest. The stage is never moved or resized during a morph.
    private func layoutStage() {
        guard let visible = currentScreen?.visibleFrame else { return }
        var maxHeight = StageGeometry.maxPanelHeight(corner: corner, anchor: model.anchor, visible: visible)
        // A test instance can run at the height limit of a smaller screen.
        let environment = ProcessInfo.processInfo.environment
        if environment["WOOZY_TODO_DB"] != nil, let limit = environment["WOOZY_TODO_TEST_MAX_HEIGHT"].flatMap(Double.init) { maxHeight = min(maxHeight, limit) }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { model.maxPanelHeight = maxHeight }
        let size = StageGeometry.stageSize(maxPanelHeight: maxHeight)
        let origin = StageGeometry.stageOrigin(corner: corner, anchor: model.anchor, stage: size)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    /// A test instance sits past every display unless it names a place, so no test pill ever covers his real one. Its window still draws and can be captured by id.
    private var runsOffscreen: Bool {
        let environment = ProcessInfo.processInfo.environment
        guard environment["WOOZY_TODO_DB"] != nil else { return false }
        return environment["WOOZY_TODO_TEST_ORIGIN"] == nil || environment["WOOZY_TODO_TEST_OFFSCREEN"] == "1"
    }

    private func placeInitially() {
        let environment = ProcessInfo.processInfo.environment
        if environment["WOOZY_TODO_DB"] != nil, let raw = environment["WOOZY_TODO_TEST_ORIGIN"] {
            let parts = raw.split(separator: ",")
            if parts.count == 3, let x = Double(parts[0]), let y = Double(parts[1]), let anchor = StageAnchor(rawValue: String(parts[2])) {
                model.anchor = anchor
                corner = CGPoint(x: x, y: y)
                layoutStage()
                return
            }
        }
        if runsOffscreen {
            // Level with the main display, so its height limit is what the real one gets there.
            guard let primary = cachedScreens.first(where: \.isMain) ?? cachedScreens.first else {
                needsReclamp = true
                return
            }
            let visible = primary.visibleFrame
            let leftmost = cachedScreens.map(\.frame.minX).min() ?? 0
            model.anchor = .topRight
            corner = CGPoint(x: leftmost - StageGeometry.stageWidth - 200, y: visible.maxY - StageGeometry.edgeInset)
            layoutStage()
            return
        }
        if let saved = loadPosition() {
            model.anchor = saved.anchor
            corner = saved.corner
        } else if let primary = cachedScreens.first(where: \.isMain) ?? cachedScreens.first {
            let visible = primary.visibleFrame
            model.anchor = .topRight
            corner = CGPoint(x: visible.maxX - StageGeometry.edgeInset, y: visible.maxY - StageGeometry.edgeInset)
        } else {
            needsReclamp = true
            return
        }
        layoutStage()
    }

    private func screenParametersChanged() {
        refreshScreenCache()
        if runsOffscreen { return }
        abandonStepAside()
        guard !cachedScreens.isEmpty else {
            needsReclamp = true
            return
        }
        guard model.form == .pill, !model.dragging, glideLink == nil else {
            needsReclamp = true
            // With the display gone it's unreachable until it moves, so this can't wait for a rest that may never come.
            if !model.dragging, glideLink == nil, !cornerIsOnScreen { reclampNow() }
            return
        }
        reclampNow()
    }

    private var cornerIsOnScreen: Bool {
        let pill = CGSize(width: model.pillWidth, height: StageGeometry.pillHeight)
        return StageGeometry.isOnScreen(corner: corner, anchor: model.anchor, pill: pill, screens: cachedScreens.map(\.frame))
    }

    private func reclampNow() {
        guard let visible = currentScreen?.visibleFrame else {
            needsReclamp = true
            return
        }
        needsReclamp = false
        let size = CGSize(width: model.pillWidth, height: StageGeometry.pillHeight)
        corner = StageGeometry.reclamp(corner: corner, anchor: model.anchor, pill: size, visible: visible)
        layoutStage()
        savePosition()
        gate.update()
        fullscreen.evaluate()
    }

    /// Whatever opens the panel opens it somewhere he can reach it.
    private func ensureReachable() {
        // A test instance can run wholly off screen, so a capture never covers what he's doing.
        if runsOffscreen { return }
        if !cornerIsOnScreen { reclampNow() }
    }

    // MARK: Position persistence

    private static func uuid(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    /// His place, never where it has stepped aside to.
    private func savePosition() {
        let saved = dodgeHome ?? corner
        guard let screen = homeScreen else { return }
        settings.set(screen.uuid, forKey: "stageDisplayUUID")
        settings.set(model.anchor.rawValue, forKey: "stageAnchor")
        settings.set(Double(saved.x - screen.visibleFrame.minX), forKey: "stageOffsetX")
        settings.set(Double(saved.y - screen.visibleFrame.minY), forKey: "stageOffsetY")
    }

    private func loadPosition() -> (anchor: StageAnchor, corner: CGPoint)? {
        guard let rawAnchor = settings.string(forKey: "stageAnchor"), let anchor = StageAnchor(rawValue: rawAnchor),
              settings.object(forKey: "stageOffsetX") != nil else { return nil }
        let wanted = settings.string(forKey: "stageDisplayUUID")
        guard let screen = cachedScreens.first(where: { $0.uuid == wanted }) ?? cachedScreens.first(where: \.isMain) ?? cachedScreens.first else {
            return nil
        }
        let visible = screen.visibleFrame
        let point = CGPoint(x: visible.minX + settings.double(forKey: "stageOffsetX"), y: visible.minY + settings.double(forKey: "stageOffsetY"))
        let pill = CGSize(width: StageGeometry.pillMinWidth, height: StageGeometry.pillHeight)
        return (anchor, StageGeometry.reclamp(corner: point, anchor: anchor, pill: pill, visible: visible))
    }

    // MARK: Form

    private func setForm(_ form: SurfaceForm) {
        guard model.form != form else { return }
        if form == .panel {
            // Reopening within a second skips the stagger.
            model.skipStagger = Date().timeIntervalSince(lastCloseAt) < 1
            model.requestEngineRefresh()
            model.settleTravel()
        } else {
            lastCloseAt = Date()
            model.cursor = nil
            model.hoveredRow = nil
            model.surfaceCollapsed()
            model.settleTravelHome()
        }
        beginMorphActivity()
        sidestep.morphed()
        if form == .pill { noteCloseForMisclick() } else { panelTouched = false }
        model.form = form
        gate.update()
        resetIdle()
        if form == .pill {
            scheduleAnchorCheck()
            // Once the shape has closed, so the next open starts where the fit rule puts it and nothing jumps on the way there.
            let closing = lastCloseAt
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, self.model.form == .pill, self.lastCloseAt == closing else { return }
                self.model.settleMore()
            }
        }
    }

    /// Motion runs on the main thread; hold off App Nap and timer coalescing for the length of the morph.
    private func beginMorphActivity() {
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Panel morph")
        }
        activityEnd?.cancel()
        activityEnd = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self, let activity = self.activity else { return }
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    func openByClick() {
        ensureReachable()
        if hiddenForFullscreen { showStage() }
        trigger = .click
        model.captureImmediate = false
        setForm(.panel)
    }

    /// Option-Space. All in one tick, so keystrokes typed during the morph land in the field.
    func hotkeyPressed() {
        // The tutorial's last step asks for exactly this, so it closes even when a click has taken the keyboard elsewhere.
        if panel.isKeyWindow || (model.form == .panel && model.tutorialStep == .hide) {
            leave(fromHotkey: true)
            return
        }
        stopGlide()
        stopSlide()
        sidestep.touched(via: "hotkey")
        clickOpen = nil
        ensureReachable()
        if hiddenForFullscreen { showStage() }
        if !panel.isVisible { panel.orderFrontRegardless() }
        focusCapture()
        model.captureImmediate = true
        setForm(.panel)
    }

    /// The caret in the capture field, so typing lands there at once. Also the very first launch, which opens on the tutorial's first step.
    func focusCapture() {
        panel.makeKey()
        let field = CaptureFieldBox.shared.field
        panel.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        trigger = .keyboard
        model.isKey = true
    }

    /// The single primitive that gives the keyboard back. There's no supported "stop being key" call, so the window is
    /// reordered out and back inside one tick.
    func releaseKey() {
        guard panel.isKeyWindow else { return }
        releasing = true
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        releasing = false
        model.isKey = false
        // After a rejected add the panel stays open without the keyboard, and closes like a clicked-open one.
        trigger = .click
    }

    /// Esc, Return with nothing to do, Command-W, and the hotkey while key. Keyboard first, then the shape.
    func leave(fromHotkey: Bool = false) {
        releaseKey()
        if keepOpen && !fromHotkey { return }
        setForm(.pill)
        returnToFullscreenHiddenIfNeeded()
    }

    /// The Close control always closes. A capture success only closes when Keep open is off.
    func closeFromAction(explicit: Bool = false) {
        if keepOpen && !explicit { return }
        releaseKey()
        setForm(.pill)
        returnToFullscreenHiddenIfNeeded()
    }

    private func keyChanged(_ isKey: Bool) {
        if isKey {
            model.isKey = true
            // A click in the field also takes key. From then on it behaves like a hotkey session.
            trigger = .keyboard
            return
        }
        guard !releasing else { return }
        model.isKey = false
        if trigger == .keyboard, !keepOpen {
            setForm(.pill)
            returnToFullscreenHiddenIfNeeded()
        }
    }

    private func clickedOutside() {
        guard model.form == .panel, !keepOpen else { return }
        if panel.isKeyWindow {
            releaseKey()
        }
        setForm(.pill)
        returnToFullscreenHiddenIfNeeded()
    }

    // MARK: Idle close

    private func resetIdle() {
        idleTimer?.invalidate()
        idleTimer = nil
        pointerLeftAt = nil
        guard model.form == .panel, !keepOpen else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.idleTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    private func idleTick() {
        guard model.form == .panel, trigger == .click, !model.isKey else { return }
        if model.pointerInside || model.blocksIdleClose {
            pointerLeftAt = nil
            return
        }
        let left = pointerLeftAt ?? Date()
        pointerLeftAt = left
        if Date().timeIntervalSince(left) >= 12 {
            setForm(.pill)
            returnToFullscreenHiddenIfNeeded()
        }
    }

    // MARK: Drag and glide

    private func mouseDown(isPill: Bool) {
        stopGlide()
        stopSlide()
        sidestep.touched(via: isPill && model.form == .pill ? "click" : nil)
        dragStartOrigin = panel.frame.origin
        dragSamples = []
        if isPill, model.form == .pill {
            model.pillPressed = true
            pillPressPoint = NSEvent.mouseLocation
        }
    }

    private func dragStarted() {
        // Where he drags it to is his new place, so a step aside is over.
        if dodgeHome != nil {
            dodgeHome = nil
            sidestep.homeMoved()
            updateDodgeTimer()
        }
        model.pillPressed = false
        model.dragging = true
        gate.update()
    }

    private func dragMoved(_ delta: NSPoint) {
        let origin = CGPoint(x: dragStartOrigin.x + delta.x, y: dragStartOrigin.y + delta.y)
        panel.setFrameOrigin(origin)
        corner = StageGeometry.corner(stageOrigin: origin, anchor: model.anchor, stage: panel.frame.size)
        dragSamples.append((CACurrentMediaTime(), origin))
        if dragSamples.count > 3 { dragSamples.removeFirst() }
    }

    private func mouseUp(isPill: Bool, dragged: Bool) {
        model.pillPressed = false
        sidestep.touched(via: nil)
        guard dragged else {
            if isPill, model.form == .pill {
                openByClick()
                // Watched for a misclick: closed again quickly with nothing done.
                clickOpen = (ProcessInfo.processInfo.systemUptime, pillPressPoint)
                panelTouched = false
            }
            return
        }
        model.dragging = false
        let velocity = StageGeometry.releaseVelocity(samples: dragSamples)
        guard let visible = currentScreen?.visibleFrame else { return }
        let shape = StageGeometry.shapeRect(corner: corner, anchor: model.anchor, size: model.targetSize)
        let settled = StageGeometry.settle(shape: shape, velocity: velocity, visible: visible)
        let targetCorner = StageGeometry.cornerPoint(of: settled, anchor: model.anchor)
        let target = StageGeometry.stageOrigin(corner: targetCorner, anchor: model.anchor, stage: panel.frame.size)
        startGlide(to: target, velocity: velocity)
    }

    private func startGlide(to target: CGPoint, velocity: CGVector) {
        stopGlide()
        if Motion.reduce {
            panel.setFrameOrigin(target)
            glideFinished()
            return
        }
        glideFrom = panel.frame.origin
        glideTo = target
        glideVelocity = velocity
        glideStart = CACurrentMediaTime()
        let link = panel.displayLink(target: self, selector: #selector(glideStep(_:)))
        link.add(to: .main, forMode: .common)
        glideLink = link
    }

    @objc private func glideStep(_ link: CADisplayLink) {
        let time = CACurrentMediaTime() - glideStart
        let x = glideSpring.value(fromValue: Double(glideFrom.x), toValue: Double(glideTo.x), initialVelocity: Double(glideVelocity.dx), time: time)
        let y = glideSpring.value(fromValue: Double(glideFrom.y), toValue: Double(glideTo.y), initialVelocity: Double(glideVelocity.dy), time: time)
        panel.setFrameOrigin(CGPoint(x: x, y: y))
        corner = StageGeometry.corner(stageOrigin: panel.frame.origin, anchor: model.anchor, stage: panel.frame.size)
        if time > 0.2, hypot(x - glideTo.x, y - glideTo.y) < 0.25 {
            panel.setFrameOrigin(glideTo)
            stopGlide()
            glideFinished()
        }
    }

    private func stopGlide() {
        glideLink?.invalidate()
        glideLink = nil
    }

    private func glideFinished() {
        corner = StageGeometry.corner(stageOrigin: panel.frame.origin, anchor: model.anchor, stage: panel.frame.size)
        gate.update()
        if model.form == .pill { swapAnchorIfNeeded() } else { savePosition() }
    }

    // MARK: StageAnchor

    /// After a close settles: if the panel was dragged across a midline while open, the anchor swap happens now.
    private func scheduleAnchorCheck() {
        anchorSwapCheck?.cancel()
        anchorSwapCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Motion.reduce ? 150 : 360))
            guard !Task.isCancelled, let self, self.model.form == .pill, !self.model.dragging, self.glideLink == nil else { return }
            self.swapAnchorIfNeeded()
        }
    }

    /// Origin and alignment change together, with no animation, so the shape stays exactly where it was.
    private func swapAnchorIfNeeded() {
        if runsOffscreen { return }
        // Standing aside isn't a place he chose: nothing swaps or saves until it's home.
        if dodgeHome != nil {
            layoutStage()
            gate.update()
            return
        }
        if needsReclamp { reclampNow() }
        let size = CGSize(width: model.pillWidth, height: StageGeometry.pillHeight)
        let shape = StageGeometry.shapeRect(corner: corner, anchor: model.anchor, size: size)
        guard let visible = currentScreen?.visibleFrame else {
            needsReclamp = true
            return
        }
        let wanted = StageGeometry.anchor(forShape: shape, visible: visible)
        if wanted != model.anchor {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                model.anchor = wanted
                corner = StageGeometry.cornerPoint(of: shape, anchor: wanted)
                layoutStage()
            }
            hosting.layoutSubtreeIfNeeded()
        } else {
            layoutStage()
        }
        savePosition()
        gate.update()
    }

    // MARK: Fullscreen

    private func fullscreenChanged(_ covered: Bool) {
        if covered {
            guard model.form == .pill, !hiddenForFullscreen else { return }
            hideStage()
        } else if hiddenForFullscreen {
            showStageWhenPointerFree()
        }
    }

    private func hideStage() {
        hiddenForFullscreen = true
        model.stageVisible = false
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard let self, self.hiddenForFullscreen, !self.model.stageVisible else { return }
            self.panel.orderOut(nil)
        }
    }

    private func showStage() {
        hiddenForFullscreen = false
        panel.orderFrontRegardless()
        model.stageVisible = true
    }

    private func showStageWhenPointerFree() {
        if targetRect.contains(NSEvent.mouseLocation) {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.hiddenForFullscreen else { return }
                self.showStageWhenPointerFree()
            }
        } else {
            showStage()
        }
    }

    private func returnToFullscreenHiddenIfNeeded() {
        fullscreen.evaluate()
    }

    // MARK: Stepping aside

    /// Mouse and wheel events only. Global monitors for these need no Accessibility permission (only key events do), the same as
    /// HitGate's monitor; local ones see only this app's own events. Each event is a few comparisons; the window list is read only for
    /// a click, a scroll, a misclick or a rest, and nothing runs per frame while the pointer is away.
    private func startSidestep() {
        dodgeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            let point = event.window == nil ? event.locationInWindow : NSEvent.mouseLocation
            let time = event.timestamp
            MainActor.assumeIsolated { self?.pointerMoved(point, at: time) }
        }
        // Presses, drags and wheels that go to other apps: context for the drag, beside-click and rest signals.
        dodgeButtonsMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel]) { [weak self] event in
            let point = event.window == nil ? event.locationInWindow : NSEvent.mouseLocation
            let time = event.timestamp
            let type = event.type
            MainActor.assumeIsolated { self?.elsewhere(type, at: point, time: time) }
        }
        // This app's own: a scroll on the collapsed pill, and whether anything was done in the open panel.
        dodgeLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            let type = event.type
            let keyCode = type == .keyDown ? event.keyCode : 0
            let time = event.timestamp
            MainActor.assumeIsolated { self?.own(type, keyCode: keyCode, time: time) }
            return event
        }
    }

    private func elsewhere(_ type: NSEvent.EventType, at point: CGPoint, time: TimeInterval) {
        guard !hiddenForFullscreen, glideLink == nil else { return }
        switch type {
        case .leftMouseDown: sidestep.pressedElsewhere(at: point, time: time)
        case .rightMouseDown, .scrollWheel: sidestep.scrolledElsewhere(time: time)
        case .leftMouseUp:
            guard let visible = homeScreen?.visibleFrame else { return }
            sidestep.releasedElsewhere(at: point, time: time, home: homePillRect, visible: visible)
        case .leftMouseDragged:
            guard let visible = homeScreen?.visibleFrame else { return }
            sidestep.pointer(point, at: time, home: homePillRect, visible: visible)
        default: break
        }
        updateDodgeTimer()
    }

    private func own(_ type: NSEvent.EventType, keyCode: UInt16, time: TimeInterval) {
        if model.form == .panel {
            // Esc is a way to close, not a use.
            if type != .keyDown || keyCode != 53 { panelTouched = true }
            return
        }
        if type == .scrollWheel, !hiddenForFullscreen, glideLink == nil, let visible = homeScreen?.visibleFrame {
            sidestep.scrolledOnPill(at: NSEvent.mouseLocation, time: time, home: homePillRect, visible: visible)
            updateDodgeTimer()
        }
    }

    private func pointerMovedOnStage() {
        guard model.form == .pill else { return }
        pointerMoved(NSEvent.mouseLocation, at: NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
    }

    /// Opened with a click and closed within the misclick window, with no click, key, scroll or text in between: the click was meant for
    /// what's under the pill.
    private func noteCloseForMisclick() {
        defer { clickOpen = nil }
        guard let open = clickOpen, ProcessInfo.processInfo.systemUptime - open.at <= sidestep.tuning.misclickWindow,
              !panelTouched, model.draft.isEmpty, !model.isKey else { return }
        sidestep.misclicked(at: open.point)
        updateDodgeTimer()
    }

    /// The pill's frame at his place, which is where it is unless it's standing aside.
    private var homePillRect: CGRect {
        StageGeometry.shapeRect(corner: dodgeHome ?? corner, anchor: model.anchor, size: CGSize(width: model.pillWidth, height: StageGeometry.pillHeight))
    }

    private var homeScreen: ScreenMetrics? {
        screen(containing: homePillRect)
    }

    private func pointerMoved(_ point: CGPoint, at time: TimeInterval) {
        guard !hiddenForFullscreen, glideLink == nil, let visible = homeScreen?.visibleFrame else { return }
        sidestep.pointer(point, at: time, home: homePillRect, visible: visible)
        updateDodgeTimer()
    }

    /// A 4 Hz look only while it stands aside, a misclick is waiting for its close to settle, or the pointer rests on the pill, so time
    /// can pass with the pointer still. Never otherwise.
    private func updateDodgeTimer() {
        let wanted = sidestep.wantsTicks || (model.form == .pill && model.pointerInside)
        if wanted, dodgeTimer == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let visible = self.homeScreen?.visibleFrame {
                        self.sidestep.idle(cursor: NSEvent.mouseLocation, home: self.homePillRect, visible: visible)
                    }
                    self.updateDodgeTimer()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            dodgeTimer = timer
        } else if !wanted, let timer = dodgeTimer {
            timer.invalidate()
            dodgeTimer = nil
        }
    }

    /// Slides along the edge to an offset from home, or home with nil. One critically damped spring, like the glide; at once when the
    /// response is 0. His saved place is never touched.
    private func slide(to offset: CGVector?, response: Double) {
        stopGlide()
        stopSlide(recording: false)
        let home = dodgeHome ?? corner
        if offset != nil, dodgeHome == nil { dodgeHome = home }
        let target = offset.map { CGPoint(x: home.x + $0.dx, y: home.y + $0.dy) } ?? home
        slideReturning = offset == nil
        if response <= 0 {
            corner = target
            slideFinished()
            return
        }
        slideSpring = Spring(response: response, dampingRatio: 1)
        slideFrom = corner
        slideTo = target
        slideStart = CACurrentMediaTime()
        let link = panel.displayLink(target: self, selector: #selector(slideStep(_:)))
        link.add(to: .main, forMode: .common)
        slideLink = link
        updateDodgeTimer()
    }

    @objc private func slideStep(_ link: CADisplayLink) {
        let time = CACurrentMediaTime() - slideStart
        let x = slideSpring.value(fromValue: Double(slideFrom.x), toValue: Double(slideTo.x), initialVelocity: 0, time: time)
        let y = slideSpring.value(fromValue: Double(slideFrom.y), toValue: Double(slideTo.y), initialVelocity: 0, time: time)
        corner = CGPoint(x: x, y: y)
        panel.setFrameOrigin(StageGeometry.stageOrigin(corner: corner, anchor: model.anchor, stage: panel.frame.size))
        gate.update()
        if time > 0.1, hypot(x - slideTo.x, y - slideTo.y) < 0.25 {
            slideLink?.invalidate()
            slideLink = nil
            corner = slideTo
            slideFinished()
        }
    }

    private func slideFinished() {
        if slideReturning, let home = dodgeHome {
            // Exactly home, to the point.
            corner = home
            dodgeHome = nil
        }
        layoutStage()
        gate.update()
        updateDodgeTimer()
    }

    /// He touched it mid-slide: it stops where it is, and the step-aside state follows it there.
    private func stopSlide(recording: Bool = true) {
        guard let link = slideLink else { return }
        link.invalidate()
        slideLink = nil
        guard recording, let home = dodgeHome else { return }
        sidestep.stopped(at: CGVector(dx: corner.x - home.x, dy: corner.y - home.y))
        if !sidestep.isAside {
            corner = home
            dodgeHome = nil
        }
        layoutStage()
        updateDodgeTimer()
    }

    /// A display change: back to his place at once, and the step is forgotten.
    private func abandonStepAside() {
        slideLink?.invalidate()
        slideLink = nil
        guard let home = dodgeHome else { return }
        corner = home
        dodgeHome = nil
        sidestep.homeMoved()
        layoutStage()
        updateDodgeTimer()
    }

    /// Test-only: step aside by an offset (nil for home) at once, as the pointer would make it.
    func stepAsideForTest(_ offset: CGVector?) { slide(to: offset, response: 0) }
    var cornerForTest: CGPoint { corner }
    var homeForTest: CGPoint? { dodgeHome }
    func savePositionForTest() { savePosition() }
    var sidestepForTest: PillSidestep { sidestep }
    func setScreensForTest(_ screens: [ScreenMetrics]) {
        screenProvider = { screens }
        screenParametersChanged()
    }
    func pointerMovedForTest(_ point: CGPoint, at time: TimeInterval) { pointerMoved(point, at: time) }
}
