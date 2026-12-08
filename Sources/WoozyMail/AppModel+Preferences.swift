// The app model's side of Settings' choices: acting on a preference the moment it changes (the Dock badge, the clock words, the updater, writing ahead, the account new mail starts from, the week's first day), and opening Settings on a page.
import AppKit
import Foundation
import WoozyMailCore

extension AppModel {
    /// Called by the store after any preference is set or reset. Only what must be pushed is here; everything else is read where
    /// it is used.
    func preferenceChanged(_ key: Preferences.Key) {
        switch key {
        case .dockBadge: updateDockBadge()
        case .clock: if appliesClockEverywhere { ClockWords.style = preferences.clock }
        case .checksForUpdates: setsUpdateChecks?(preferences.checksForUpdates)
        case .draftsAhead: if preferences.draftsAhead { schedulePredrafts() }
        case .newMailFrom: compose.preferredAccountChanged()
        case .weekStart: calendar.weekStartChanged()
        default: break
        }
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
