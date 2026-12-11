// The app model's side of Settings' choices: acting on a preference the moment it changes (the Dock badge, the clock words, the updater, writing ahead, the account new mail starts from, the week's first day and whether it shows weekends, a place switched off while on show, the Undo send time, and the poll interval and draft writer pushed to the mail service), and opening Settings on a page.
import AppKit
import Foundation
import WoozyMailCore

extension AppModel {
    /// Called by the store after any preference is set or reset. Only what must be pushed is here; everything else is read where
    /// it is used.
    func preferenceChanged(_ key: Preferences.Key) {
        switch key {
        case .dockBadge: updateDockBadge()
        case .notifications, .quietHours, .quietFrom, .quietTo, .eventAlerts, .eventAlertMinutes, .allDayMorning, .allDayHour,
             .taskReminders: pushNotificationPreferences()
        case .clock: if appliesClockEverywhere { ClockWords.style = preferences.clock }
        case .checksForUpdates: setsUpdateChecks?(preferences.checksForUpdates)
        case .draftsAhead: if preferences.draftsAhead { schedulePredrafts() }
        case .newMailFrom: compose.preferredAccountChanged()
        case .weekStart: calendar.weekStartChanged()
        case .showsWeekends: calendar.weekendsChanged()
        case .showsCalendar, .showsTasks: leaveSwitchedOffPlace()
        case .undoSendSeconds: if followsUndoSend { sendHold = .seconds(preferences.undoSendSeconds) }
        case .refreshSeconds: setsRefreshInterval?(preferences.refreshSeconds)
        case .draftWriter:
            setsDraftWriter?(preferences.draftWriter)
            Task { await self.refreshAIStatusNow() }
        default: break
        }
    }

    /// The app: Send holds for Settings' "Undo send" from now on, and again each time it changes. A send already held keeps the
    /// time it was held with. Tests and pictures set `sendHold` themselves instead.
    func followUndoSend() {
        followsUndoSend = true
        sendHold = .seconds(preferences.undoSendSeconds)
    }

    /// The app, once the mail service can take them: hands it the poll interval and who writes drafts, now and on each change.
    func pushServicePreferences() {
        setsRefreshInterval?(preferences.refreshSeconds)
        setsDraftWriter?(preferences.draftWriter)
    }

    /// Hands Settings' banner choices to the new-mail watch: at launch and on each change.
    func pushNotificationPreferences() {
        newMail.scope = preferences.notifications
        newMail.quietHours = preferences.quietHours ? QuietHours(from: preferences.quietFrom, to: preferences.quietTo) : nil
        alerts.settings = AlertSettings(eventAlerts: preferences.eventAlerts, eventMinutes: preferences.eventAlertMinutes,
                                        allDayMorning: preferences.allDayMorning, allDayHour: preferences.allDayHour,
                                        taskReminders: preferences.taskReminders)
        newMail.alertsWanted = preferences.eventAlerts || preferences.taskReminders
    }

    /// What the Dock icon's badge says now, by Settings' Dock badge choice.
    var dockBadgeLabel: String? { Badge.label(for: snapshot.rows.map(withHandled), mode: preferences.dockBadge) }

    /// The live app only: puts the badge on the Dock icon.
    func updateDockBadge() {
        guard setsDockBadge else { return }
        NSApp.dockTile.badgeLabel = dockBadgeLabel
    }

    /// The live app: the clock words wear Settings' choice from now on.
    func applyClockEverywhere() {
        appliesClockEverywhere = true
        ClockWords.style = preferences.clock
    }

    /// The accounts the "New emails are sent from" row offers: every connected account.
    var newMailAccounts: [MailAccount] { accounts }

    /// Mail Accounts' model for Settings' Accounts page, made on first use where the app can make one.
    func accountsSettingsModel() -> MailAccountsModel? {
        if let accountsSettings { return accountsSettings }
        guard let make = makeAccountsSettings else { return nil }
        let made = make()
        accountsSettings = made
        return made
    }
}
