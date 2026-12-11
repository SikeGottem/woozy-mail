// When the pill steps out: another app's window fills the stage's display (a heuristic that reads owner, layer and bounds only), or the app in front shows the task list itself.
import AppKit
import WoozyTodoCore

@MainActor
final class FullscreenWatcher {
    private weak var panel: NSPanel?
    private let onChange: (Bool) -> Void
    private var observers: [NSObjectProtocol] = []
    private var settleCheck: Task<Void, Never>?

    init(panel: NSPanel, onChange: @escaping (Bool) -> Void) {
        self.panel = panel
        self.onChange = onChange
    }

    func start() {
        stop()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluateAcrossTransition() }
            })
        }
        evaluate()
    }

    func stop() {
        settleCheck?.cancel()
        settleCheck = nil
        let center = NSWorkspace.shared.notificationCenter
        for observer in observers { center.removeObserver(observer) }
        observers.removeAll()
    }

    deinit {
        settleCheck?.cancel()
        let center = NSWorkspace.shared.notificationCenter
        for observer in observers { center.removeObserver(observer) }
    }

    func evaluate() {
        onChange(anotherAppCoversScreen() || StageGeometry.pillStepsOut(forFrontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier))
    }

    /// A window is still animating into its Space when the notification fires, so check again once it has landed.
    private func evaluateAcrossTransition() {
        evaluate()
        settleCheck?.cancel()
        settleCheck = Task { [weak self] in
            for delay in [0.7, 1.5] {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                self?.evaluate()
            }
        }
    }

    /// Any app counts, not just the frontmost: a video fullscreen on this display still covers it while he types on another.
    private func anotherAppCoversScreen() -> Bool {
        guard let panel, let screen = panel.screen ?? NSScreen.main,
              let primaryHeight = NSScreen.screens.first?.frame.height,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return false }
        // Window bounds use a top-left origin.
        let frame = screen.frame
        let display = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        let own = ProcessInfo.processInfo.processIdentifier
        return windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? pid_t) != own,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return StageGeometry.windowFillsDisplay(window: rect, display: display, safeTop: screen.safeAreaInsets.top)
        }
    }
}
