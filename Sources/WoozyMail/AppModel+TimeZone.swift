// When the Mac changes time zone (travel, or a change in System Settings): the zone is read again, the calendar is fetched for
// the new days, alerts are set again for the new hours, and the clock words redraw.
import AppKit
import Foundation
import WoozyMailCore

extension AppModel {
    /// Listens for the Mac's time zone changing, for as long as the app runs.
    func watchTimeZone() {
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.timeZoneChanged() }
        }
    }

    /// The zone moved: every day and hour is worked out again from it.
    func timeZoneChanged() {
        NSTimeZone.resetSystemTimeZone()
        Task { await calendar.refresh() }
        rescheduleAlerts()
        calendar.tick()
    }
}
