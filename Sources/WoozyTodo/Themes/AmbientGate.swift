// When a theme's ambient motion may run: only while the panel's window is actually visible (not covered or on a hidden space), the screen is awake and unlocked; the views add Reduce Motion, the Theme animations preference and the stage being shown.
import AppKit
import Observation

@MainActor
@Observable
final class AmbientGate {
    /// The window is at least partly visible on screen (AppKit's occlusion state).
    private(set) var windowVisible = true
    private(set) var screenAwake = true
    private(set) var unlocked = true
    private(set) var lowPowerMode = false

    var allowsMotion: Bool { windowVisible && screenAwake && unlocked && !lowPowerMode }

    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(window: NSWindow?) {
        if let window {
            windowVisible = window.occlusionState.contains(.visible)
            lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        let local = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        func watch(_ center: NotificationCenter, _ name: Notification.Name, object: AnyObject? = nil, _ change: @escaping @MainActor (AmbientGate, Notification) -> Void) {
            let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { if let self { change(self, note) } }
            }
            observers.append((center, token))
        }
        if let window {
            watch(local, NSWindow.didChangeOcclusionStateNotification, object: window) { gate, _ in
                gate.windowVisible = window.occlusionState.contains(.visible)
            }
        }
        watch(local, .NSProcessInfoPowerStateDidChange) { gate, _ in
            gate.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        watch(workspace, NSWorkspace.screensDidSleepNotification) { gate, _ in gate.screenAwake = false }
        watch(workspace, NSWorkspace.screensDidWakeNotification) { gate, _ in gate.screenAwake = true }
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification) { gate, _ in gate.unlocked = false }
        watch(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { gate, _ in gate.unlocked = true }
        watch(distributed, Notification.Name("com.apple.screenIsLocked")) { gate, _ in gate.unlocked = false }
        watch(distributed, Notification.Name("com.apple.screenIsUnlocked")) { gate, _ in gate.unlocked = true }
    }

    /// Tests: set the inputs directly.
    func setForTest(windowVisible: Bool? = nil, screenAwake: Bool? = nil, unlocked: Bool? = nil, lowPowerMode: Bool? = nil) {
        if let windowVisible { self.windowVisible = windowVisible }
        if let screenAwake { self.screenAwake = screenAwake }
        if let unlocked { self.unlocked = unlocked }
        if let lowPowerMode { self.lowPowerMode = lowPowerMode }
    }

    isolated deinit {
        for (center, token) in observers { center.removeObserver(token) }
    }
}

extension AmbientState {
    /// The live state: motion runs only when everything allows it. Reduce Motion and the preference stop effects too.
    @MainActor
    static func live(gate: AmbientGate?, stageVisible: Bool, themeAnimations: Bool, reduceMotion: Bool) -> AmbientState {
        let effects = themeAnimations && !reduceMotion
        return AmbientState(running: effects && stageVisible && (gate?.allowsMotion ?? false), stillTime: 0, effects: effects)
    }
}
