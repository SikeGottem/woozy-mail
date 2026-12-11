// When the Mac changes time zone (travel, or a change in System Settings): the zone is read again, the calendar is fetched for
// the new days, alerts are set again for the new hours, and the clock words redraw.
import AppKit
import Foundation
import ObjectiveC
import WoozyMailCore

private final class TimeZoneObserverBox {
    private let token: NSObjectProtocol
    init(token: NSObjectProtocol) { self.token = token }
    deinit { NotificationCenter.default.removeObserver(token) }
}

private nonisolated(unsafe) var timeZoneObserverKey: UInt8 = 0

extension AppModel {
    /// Listens for the Mac's time zone changing, for as long as the app runs.
    func watchTimeZone() {
        guard objc_getAssociatedObject(self, &timeZoneObserverKey) == nil else { return }
        let token = NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.timeZoneChanged() }
        }
        objc_setAssociatedObject(self, &timeZoneObserverKey, TimeZoneObserverBox(token: token), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    /// The zone moved: every day and hour is worked out again from it, alerts re-register immediately and again once refreshed.
    func timeZoneChanged() {
        NSTimeZone.resetSystemTimeZone()
        let refreshTask = calendar.timeZoneChanged()
        rescheduleAlerts()
        Task { @MainActor [weak self] in
            await refreshTask.value
            self?.rescheduleAlerts()
        }
    }
}
