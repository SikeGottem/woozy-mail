// The setup card shown over the window on first launch (or when replayed via Restart First-Time Setup), or Settings in its place when opened from the app menu, and the card in the reading pane that says how to connect a mail account when there is none.
import SwiftUI
import WoozyMailCore

struct SetupCard: View {
    @Bindable var model: AppModel

    var body: some View {
        if model.setup?.showsThemes == true {
            // Settings: its own tabbed card (Settings.swift). The profile is its Writing page.
            SettingsCard(model: model)
        } else if model.setup != nil {
            // 7-Step Visual FTUE Studio (FTUEView.swift).
            FTUEView(model: model)
        }
    }
}

/// In the reading pane while no mail account is connected: what is missing, and the ways on.
struct ConnectCard: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        InfoCard {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("No mail account is connected yet.").type(.body, .semibold).foregroundStyle(ink.primary)
                Text("Add Gmail, Outlook or Microsoft 365, iCloud, Fastmail, Yahoo, or any mailbox with IMAP and SMTP servers. Your mail shows here as soon as an account is added.")
                    .type(.body).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.s) {
                    MailButton(title: "Add a mail account", role: .primary, size: .compact) { model.openSetup(page: .accounts) }
                    TextButton(title: "Look around with sample mail", tone: .accent,
                               help: "Opens Woozy Mail on made-up mail, with nothing connected") { model.lookAroundWithSampleMail() }
                        .padding(.leading, Space.l - Space.s)
                    TextButton(title: "Run setup guide", tone: .quiet,
                               help: "Walk through accounts, voice, look, workspace, and focus") { model.restartFTUE() }
                        .padding(.leading, Space.s)
                    Spacer(minLength: 0)
                }
                .padding(.top, Space.xs)
                TextButton(title: "Gmail needs a one-time setup: open the guide", tone: .accent, help: "Installing gog, the small free tool Woozy Mail reads Gmail through") {
                    model.openSetupGuide()
                }
            }
        }
    }
}
