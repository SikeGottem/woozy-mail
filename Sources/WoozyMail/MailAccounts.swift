// The Mail Accounts window, the one place for accounts: every connected account of every kind (label, colour, whether it is working, Remove), and adding a Gmail, an Outlook or an IMAP account (email and app password first, servers filled in from a built-in table, Advanced for the rest, a Test that signs in). Changes reach the running app without a relaunch.
import AppKit
import SwiftUI
import WoozyMailCore
import WoozyMailGmail
import WoozyMailIMAP
import WoozyMailOutlook

/// What the window holds while it is open. The password lives here only while it is being typed, and goes to the Keychain on Add.
@MainActor @Observable
final class MailAccountsModel {
    var accounts: [IMAPAccountSettings] = []
    var email = "" { didSet { if email != oldValue { guessConfirmed = false; fillServers() } } }
    /// Set when the user said the guessed servers are theirs. Until then nothing carrying the password connects to a guess.
    var guessConfirmed = false
    var password = ""
    var label = ""
    var imap = ServerSettings(host: "", port: 993, security: .tls, username: "")
    var smtp = ServerSettings(host: "", port: 465, security: .tls, username: "")
    var showAdvanced = false
    /// Set once the servers were changed by hand: a new address no longer overwrites them.
    var serversTouched = false
    /// Set once a host name itself was typed: only then is a guessed server no longer a guess.
    var hostsTouched = false
    /// What the table says about the address: "Found the settings for iCloud." and where its app passwords are made.
    var found: ProviderTable.Entry?
    var status: String?
    var statusIsProblem = false
    var busy = false

    /// Every account of every kind, hidden Gmail ones too, as Mail Accounts lists them.
    private(set) var listed: [MailAccounts.Listed] = []
    /// Which add form shows.
    var adding: AccountKindChoice = .gmail
    /// The account whose Remove was clicked once and is asking to be sure.
    var confirmingRemoval: String?
    /// What the last Remove said, by account: for Gmail, the gog command that signs it out everywhere.
    var removalNote: (text: String, command: String?)?
    let gmailAdd: AddGmailModel
    let outlookAdd: AddOutlookModel

    let home: URL
    private let passwords: PasswordStore
    private let tester: @Sendable (IMAPAccountSettings, String) async throws -> Void
    let services: AccountServices

    init(home: URL, passwords: PasswordStore = KeychainPasswordStore(),
         tester: @escaping @Sendable (IMAPAccountSettings, String) async throws -> Void = { try await IMAPProvider.test(settings: $0, password: $1) },
         services: AccountServices? = nil) {
        let services = services ?? .offline(home: home)
        self.home = home
        self.passwords = passwords
        self.tester = tester
        self.services = services
        gmailAdd = AddGmailModel(signIn: services.gmail, unhide: { try MailAccounts.setGmail($0, hidden: false, home: home) }, open: services.open)
        outlookAdd = AddOutlookModel(home: home, makeAuth: services.makeAuth, open: services.open)
        reload()
        listed = MailAccounts.listed(gmail: [], home: home)
        // The add forms report back through this model.
        gmailAdd.listed = { [weak self] in self?.listed ?? [] }
        gmailAdd.changed = { [weak self] renew in await self?.changed(renew: renew) }
        outlookAdd.changed = { [weak self] renew in await self?.changed(renew: renew) }
    }

    func reload() { accounts = IMAPAccounts.load(home: home) }

    /// Reads every account again: gog's list (in the live app), then accounts.json.
    func refreshList() async {
        listed = await services.listAccounts()
        reload()
    }

    /// Tells the running app, then lists the accounts as they are now.
    func changed(renew: Set<String> = [], forget: Set<String> = []) async {
        await services.changed(renew, forget)
        await refreshList()
    }

    /// Gmail and Outlook are connected their own way; their IMAP needs OAuth, which this window doesn't do.
    var isOAuthOnly: Bool { ProviderTable.isOAuthOnly(email: email) }

    var settings: IMAPAccountSettings {
        let address = email.trimmingCharacters(in: .whitespaces)
        let name = label.trimmingCharacters(in: .whitespaces)
        return IMAPAccountSettings(email: address, label: name.isEmpty ? (found?.isKnown == true ? found!.name : "Mail") : name,
                                   imap: trimmed(imap), smtp: trimmed(smtp))
    }

    private func trimmed(_ s: ServerSettings) -> ServerSettings {
        ServerSettings(host: s.host.trimmingCharacters(in: .whitespaces).lowercased(), port: s.port, security: s.security,
                       username: s.username.trimmingCharacters(in: .whitespaces))
    }

    /// True while the servers are only guessed from the address (not from the built-in table, not typed by hand) and the user
    /// hasn't said they are right: the password must not be sent to a host nobody confirmed.
    var needsConfirm: Bool { !(found?.isKnown ?? false) && !hostsTouched && !guessConfirmed }

    func confirmGuess() { guessConfirmed = true }

    var canSubmit: Bool {
        let address = email.trimmingCharacters(in: .whitespaces)
        return !busy && !password.isEmpty && !isOAuthOnly && !needsConfirm && Recipients.read(address).valid == [address]
            && settings.imap.isUsable && settings.smtp.isUsable
    }

    /// The typed password is not kept once the window closes.
    func forgetPassword() { password = "" }

    func serversChanged() { serversTouched = true }

    /// A host name was typed by hand (a port, security or username change doesn't count).
    func hostsChanged() { serversTouched = true; hostsTouched = true }

    private func fillServers() {
        found = ProviderTable.lookup(email: email)
        guard !serversTouched, let found else { return }
        imap = found.imap
        smtp = found.smtp
    }

    /// Signs in to both servers and signs out. Sends nothing and saves nothing.
    func test() {
        guard canSubmit else { return }
        busy = true
        status = nil
        let settings = settings, password = password, tester = tester
        Task {
            do {
                try await tester(settings, password)
                show("Signed in to both servers. Nothing was sent.", problem: false)
            } catch {
                show(Self.words(error), problem: true)
                // A failed try doesn't leave the password sitting in memory.
                self.password = ""
            }
            busy = false
        }
    }

    /// Checks the settings, then keeps the password in the Keychain and the servers in accounts.json.
    func add() {
        guard canSubmit else { return }
        busy = true
        status = nil
        let settings = settings, password = password, tester = tester
        Task {
            defer { busy = false }
            do {
                try await tester(settings, password)
            } catch {
                show(Self.words(error), problem: true)
                self.password = ""
                return
            }
            do {
                try passwords.setPassword(password, for: settings.email)
                try IMAPAccounts.upsert(settings, home: home)
            } catch {
                Log.failure("accounts", "an IMAP account was not saved", error)
                show("Couldn't save the account: \(Self.words(error))", problem: true)
                self.password = ""
                return
            }
            self.password = ""
            reload()
            show("Added \(settings.email). Its mail is being read now.", problem: false)
            await changed(renew: [settings.email.lowercased()])
        }
    }

    /// Takes the account out of accounts.json and its password out of the Keychain. Nothing in the mailbox itself changes.
    func remove(_ account: IMAPAccountSettings) {
        do {
            try passwords.removePassword(for: account.email)
            try IMAPAccounts.remove(email: account.email, home: home)
        } catch {
            show("Couldn't remove it: \(Self.words(error))", problem: true)
            return
        }
        reload()
        show("Removed \(account.email) and its saved password. Its mail has left this Mac's inbox.", problem: false)
        Task { await changed(forget: [account.email.lowercased()]) }
    }

    func show(_ text: String, problem: Bool) {
        status = text
        statusIsProblem = problem
    }

    static func words(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
}

/// The Mail Accounts window: its title and line, then the content Settings' Accounts page shows too, scrolling.
struct MailAccountsView: View {
    @State var model: MailAccountsModel
    @Environment(\.ink) private var ink

    enum Field: Hashable { case email, label, imapHost, imapUser, smtpHost, smtpUser, gmail, outlookLabel, clientID, domain }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("Mail accounts").type(.title, .bold).accessibilityAddTraits(.isHeader)
                MailAccountsContent(model: model)
            }
            .padding(Space.xl)
            .frame(maxWidth: 600, alignment: .leading)
        }
        .frame(minWidth: 520, minHeight: 600)
        .background(ink.paper.ignoresSafeArea())
    }
}

/// Every account as a row, what a Remove said, and the add forms: the Mail Accounts window's content, and Settings' Accounts
/// page. Reads the list when it appears; lets go of a typed password and a waiting sign-in when it goes.
struct MailAccountsContent: View {
    @Bindable var model: MailAccountsModel
    var showsIntro = true
    var compactSignatures = false
    @Environment(\.ink) private var ink
    @FocusState private var focus: MailAccountsView.Field?
    typealias Field = MailAccountsView.Field

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if showsIntro {
                Text("Every account here feeds the one inbox. Each row's dot is the dot its mail carries in the list.")
                    .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !model.listed.isEmpty { list }
            if let note = model.removalNote { removal(note) }
            adding
        }
        .task { await model.refreshList() }
        .onDisappear {
            model.forgetPassword()
            // A sign-in still waiting stops with the window: its answer would have nowhere to go.
            model.gmailAdd.cancel()
            model.outlookAdd.cancel()
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.listed.enumerated()), id: \.element.account.id) { index, entry in
                if index > 0 { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
                AccountRow(model: model, entry: entry, compactSignatures: compactSignatures)
            }
            if !compactSignatures && model.listed.contains(where: { !$0.hidden }) {
                Text("Signatures appear under new emails, replies, and forwards from each account, and can be edited before sending.")
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.xs)
            }
        }
    }

    private func removal(_ note: (text: String, command: String?)) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(note.text).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            if let command = note.command { TerminalCommand(text: command) }
        }
    }

    private var adding: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Add an account").type(.body, .semibold).accessibilityAddTraits(.isHeader)
                .padding(.top, Space.s)
            // The app's own switch, so it draws in every theme and in pictures.
            Segmented(selection: model.adding,
                      options: AccountKindChoice.allCases.map { .init(value: $0, title: $0.rawValue, help: "Add a \($0.rawValue) account") },
                      label: "Kind of account") { model.adding = $0 }
            switch model.adding {
            case .gmail: AddGmailView(model: model.gmailAdd, focus: $focus)
            case .outlook: AddOutlookView(model: model.outlookAdd, focus: $focus)
            case .other: form
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("iCloud, Fastmail, Yahoo or any other mailbox that has IMAP, with an app password.")
                .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            labelled("Email") {
                LineField(label: "Email", text: $model.email, placeholder: "you@example.com", focus: $focus, field: Field.email, width: nil)
            }
            labelled("App password") {
                VStack(spacing: Space.xs) {
                    SecureField("App password", text: $model.password, prompt: Text("Made in your mail service's settings"))
                        .textFieldStyle(.plain)
                        .type(.body)
                    Rectangle().fill(ink.rim).frame(height: 1)
                }
            }
            if model.needsConfirm && model.found != nil && !model.isOAuthOnly {
                VStack(alignment: .leading, spacing: Space.xs) {
                    note("These servers are only a guess from your address. Your password will be sent to \(model.imap.host) and \(model.smtp.host) when you test or add. Are they your mail servers?", problem: false)
                    TextButton(title: "Yes, use these servers", tone: .accent, help: "Confirms the two servers above") { model.confirmGuess() }
                }
            }
            if model.isOAuthOnly {
                note("Gmail and Outlook sign in their own way, not with a password: use the Gmail or Outlook choice above.", problem: true)
            } else if let found = model.found {
                // While the guess note above is asking, only the app-password hint is added here.
                note(found.isKnown ? "\(found.name) settings filled in. \(found.appPasswordHint)"
                                   : model.needsConfirm ? found.appPasswordHint
                                   : "Servers guessed from your address. Check them under Advanced. \(found.appPasswordHint)", problem: false)
            }
            labelled("Name in the inbox") {
                LineField(label: "Name in the inbox", text: $model.label, placeholder: model.found?.isKnown == true ? model.found!.name : "Mail",
                          focus: $focus, field: Field.label, width: nil)
            }
            DisclosureGroup(isExpanded: $model.showAdvanced) {
                VStack(alignment: .leading, spacing: Space.m) {
                    server("Incoming (IMAP)", $model.imap, host: .imapHost, user: .imapUser)
                    server("Outgoing (SMTP)", $model.smtp, host: .smtpHost, user: .smtpUser)
                }
                .padding(.top, Space.s)
            } label: {
                Text("Advanced").type(.note, .semibold, role: .label).foregroundStyle(ink.secondary)
            }
            // Why there is no import from Apple Mail, in one sentence (docs/IMAP.md has the reasons).
            Text("Woozy Mail can't copy an account from Apple Mail, because macOS keeps Mail's settings and passwords away from other apps.")
                .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.m) {
                MailButton(title: model.busy ? "Checking…" : "Add account", busy: model.busy, help: "Signs in to check, then adds the account") { model.add() }
                    .disabled(!model.canSubmit)
                TextButton(title: "Test", tone: .accent, size: .regular, help: "Signs in to both servers and signs out. Sends nothing") { model.test() }
                    .disabled(!model.canSubmit)
                    .padding(.leading, Space.s)
                Spacer(minLength: 0)
            }
            if let status = model.status { note(status, problem: model.statusIsProblem) }
        }
    }

    private func server(_ title: String, _ value: Binding<ServerSettings>, host: Field, user: Field) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title).type(.note, .semibold, role: .label).foregroundStyle(ink.secondary)
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                LineField(label: "\(title) server", text: Binding(get: { value.wrappedValue.host }, set: { value.wrappedValue.host = $0; model.hostsChanged() }),
                          placeholder: "mail.example.com", focus: $focus, field: host, width: nil)
                TextField("Port", value: Binding(get: { value.wrappedValue.port }, set: { value.wrappedValue.port = $0; model.serversChanged() }),
                          format: .number.grouping(.never))
                    .textFieldStyle(.plain).type(.body).monospacedDigit().frame(width: 56)
            }
            Picker("Security", selection: Binding(get: { value.wrappedValue.security }, set: { value.wrappedValue.security = $0; model.serversChanged() })) {
                ForEach(ServerSecurity.allCases, id: \.self) { Text($0.words).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            LineField(label: "\(title) username", text: Binding(get: { value.wrappedValue.username }, set: { value.wrappedValue.username = $0; model.serversChanged() }),
                      placeholder: "Username", focus: $focus, field: user, width: nil)
        }
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).type(.note, .semibold, role: .label).foregroundStyle(ink.secondary)
            content()
        }
    }

    private func note(_ text: String, problem: Bool) -> some View {
        Text(text).type(.note).foregroundStyle(problem ? ink.red : ink.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// The app menu's way in.
struct MailAccountsCommand: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Mail Accounts…") { openWindow(id: MailAccountsWindow.id) }
    }
}

enum MailAccountsWindow {
    static let id = "mail-accounts"
}
