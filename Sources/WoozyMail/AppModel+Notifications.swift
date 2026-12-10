// The app model's side of new-mail banners: handing each snapshot to NewMailWatch, setting up the live notifier in the packaged app, opening the email a banner was clicked for, and the permission calls Settings' Notifications row uses.
import AppKit
import Foundation
import WoozyMailCore

extension AppModel {
    /// The packaged app only: banners go to Notification Center, and a click on one opens its email. Everywhere else nothing is shown.
    func installNotifications(arguments: [String] = CommandLine.arguments, bundle: Bundle = .main) {
        let notifier = MailNotifications.make(arguments: arguments, bundle: bundle)
        newMail.notifier = notifier
        guard let live = notifier as? LiveNotifier else { return }
        newMail.asksAtFirstSync = true
        newMail.bringForward = {
            NSApp.activate()
            if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { AppDelegate.reopen?() }
        }
        live.onOpen = { [weak self] keys in self?.openFromBanner(keys) }
        // Event alerts and task reminders go through the same notifier, and only here.
        alerts.notifier = live
        live.onOpenAlert = { [weak self] target in self?.openFromAlert(target) }
        watchAlerts()
    }

    /// Called from `apply` with each snapshot. Rows carry what was done here first (read, handled, hidden), as the list shows them.
    func noticeNewMail(_ next: InboxSnapshot) {
        let rows = next.rows.filter { !hiddenKeys.contains($0.id) }.map(withLink)
        newMail.pass(rows: rows, snoozed: next.snoozed, engineReady: next.engine == .ready, lastSync: next.lastSync, now: now)
        if let waiting = newMail.waitingToOpen {
            if now.timeIntervalSince(waiting.clicked) > newMail.openWait {
                newMail.waitingToOpen = nil
            } else if row(waiting.key) != nil {
                newMail.waitingToOpen = nil
                open(waiting.key)
            }
        }
    }

    /// A click on a banner: the app comes forward on Mail with that email open. A banner for several shows the inbox on the first.
    func openFromBanner(_ keys: [String]) {
        newMail.bringForward()
        show(.mail)
        guard let first = keys.first else { return }
        if keys.count == 1 {
            // A click that opened the app comes before the inbox is loaded: it opens once it is.
            if row(first) != nil { open(first) } else { newMail.waitingToOpen = (first, now) }
            return
        }
        if screen == .inbox, let key = keys.first(where: { row($0) != nil }) { selectedKey = key }
    }

    /// For Settings' Notifications row: asks the system when it hasn't been asked, and says what it allows now. Call it when the
    /// row is switched from None to something else, never at launch.
    func requestNotificationPermission() async -> NotificationPermission {
        let notifier = newMail.notifier
        if await notifier.permission() == .notDetermined { _ = await notifier.requestPermission() }
        return await notifier.permission()
    }

    /// What the system allows now, so the row can say when banners are off in System Settings.
    func notificationPermission() async -> NotificationPermission { await newMail.notifier.permission() }
}
