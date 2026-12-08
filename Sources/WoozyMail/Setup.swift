// The setup card (your name, the two sign-offs, how you write) shown over the window on first launch, and as Settings (the theme above it) from the app menu, and the card in the reading pane that says how to connect a mail account when there is none.
import SwiftUI
import WoozyMailCore

struct SetupCard: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.openWindow) private var openWindow
    @FocusState private var focus: Field?

    enum Field: Hashable { case name, casual, formal, style }

    var body: some View {
        if model.setup != nil {
            ZStack {
                // The window behind is still there, and out of reach until this is answered.
                ink.sidebar.opacity(0.94).ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                if isSnapshot {
                    card
                        .frame(maxWidth: 520)
                        .padding(Space.l)
                } else {
                    // Settings is taller than a short window: it scrolls there, and sits in the middle where it fits.
                    GeometryReader { proxy in
                        ScrollViewReader { reader in
                            ScrollView(.vertical) {
                                card
                                    .frame(maxWidth: 520)
                                    .padding(Space.l)
                                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .scrollIndicators(.automatic)
                            // From the command bar's Accent colour…: that row in view.
                            .onAppear { if model.setup?.atAccent == true { reader.scrollTo(AccentRow.id, anchor: .center) } }
                        }
                    }
                }
            }
            .onAppear { focus = .name }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if model.setup?.showsThemes == true {
                // Settings: the theme first, worn at once, outside Save and Cancel; then whose mail this is.
                Text("Settings").type(.title, .bold).foregroundStyle(ink.primary).accessibilityAddTraits(.isHeader)
                ThemePicker(model: model)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Mail accounts").type(.body, .semibold).foregroundStyle(ink.primary).accessibilityAddTraits(.isHeader)
                    Text("Gmail, Outlook or Microsoft 365, iCloud, Fastmail, Yahoo, or any mailbox with IMAP and SMTP servers.")
                        .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                    TextButton(title: "Add or remove mail accounts…", tone: .accent, help: "Opens Mail Accounts") { openWindow(id: MailAccountsWindow.id) }
                }
                .padding(.top, Space.s)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Whose mail is this?").type(.body, .semibold).foregroundStyle(ink.primary).accessibilityAddTraits(.isHeader)
                    Text("Replies are drafted in your name and signed the way you sign. Nothing is ever sent without your click.")
                        .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Space.s)
            } else {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Whose mail is this?").type(.title, .bold).foregroundStyle(ink.primary).accessibilityAddTraits(.isHeader)
                    Text("Replies are drafted in your name and signed the way you sign. Nothing is ever sent without your click.")
                        .type(.body).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            field("Your name", text: name, placeholder: "First and last name", field: .name)
            field("Sign-off for people you know", text: casual, placeholder: "Cheers, Alex C", field: .casual)
            field("Sign-off for formal mail", text: formal, placeholder: "Kind Regards, Alex", field: .formal)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("How you write").type(.note, .semibold, role: .label).foregroundStyle(ink.secondary)
                LineField(label: "How you write", text: style, placeholder: "A few lines on how your emails sound", focus: $focus, field: Field.style,
                          width: nil, style: .note, lines: 4...9)
                Text("In your own words. The draft is written to sound like this.").type(.note).foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s) {
                MailButton(title: Verb.save, role: .primary, help: Verb.help(Verb.save, key: "Command Return")) { model.saveSetup() }
                    .disabled(!(model.setup?.canSave ?? false))
                    .keyboardShortcut(.return, modifiers: .command)
                if model.setup?.canCancel == true {
                    TextButton(title: Verb.cancel, tone: .quiet, size: .regular, help: Verb.help(Verb.cancel, key: "Esc")) { model.cancelSetup() }
                        .padding(.leading, Space.l - Space.s)
                        .keyboardShortcut(.cancelAction)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, Space.xs)
        }
        .padding(Space.l)
        .background(RoundedRectangle(cornerRadius: ink.radius.modal, style: .continuous).fill(ink.paper))
        .blockOutline(ink, shape: RoundedRectangle(cornerRadius: ink.radius.modal, style: .continuous))
        .hardShadow(ink, shape: RoundedRectangle(cornerRadius: ink.radius.modal, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.setup?.showsThemes == true ? "Settings" : "Whose mail is this?")
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String, field: Field) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(label).type(.note, .semibold, role: .label).foregroundStyle(ink.secondary)
            LineField(label: label, text: text, placeholder: placeholder, focus: $focus, field: field, width: nil)
        }
    }

    private var name: Binding<String> {
        Binding(get: { model.setup?.fullName ?? "" }, set: { model.setup?.fullName = $0; model.setup?.nameChanged() })
    }
    private var casual: Binding<String> {
        Binding(get: { model.setup?.casual ?? "" }, set: { model.setup?.casual = $0; model.setup?.casualTouched = true })
    }
    private var formal: Binding<String> {
        Binding(get: { model.setup?.formal ?? "" }, set: { model.setup?.formal = $0; model.setup?.formalTouched = true })
    }
    private var style: Binding<String> {
        Binding(get: { model.setup?.style ?? "" }, set: { model.setup?.style = $0 })
    }
}

/// In the reading pane while no mail account is connected: what is missing, and the two ways on.
struct ConnectCard: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        InfoCard {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("No mail account is connected yet.").type(.body, .semibold).foregroundStyle(ink.primary)
                Text("Add Gmail, Outlook or Microsoft 365, iCloud, Fastmail, Yahoo, or any mailbox with IMAP and SMTP servers. Your mail shows here as soon as an account is added.")
                    .type(.body).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.s) {
                    MailButton(title: "Add a mail account", role: .primary, size: .compact) { openWindow(id: MailAccountsWindow.id) }
                    TextButton(title: "Look around with sample mail", tone: .accent,
                               help: "Opens Woozy Mail on made-up mail, with nothing connected") { model.lookAroundWithSampleMail() }
                        .padding(.leading, Space.l - Space.s)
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
