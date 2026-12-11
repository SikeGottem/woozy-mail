// Mail Accounts' list of every connected account (Gmail, Outlook, IMAP): its address, kind, label, colour dot and whether it is working, with rename, pick a colour, Remove (Gmail is hidden, not signed out of gog; Outlook forgets its tokens; IMAP its password) and Show again; plus what the window is wired to in the live app and, for tests and pictures, offline.
import AppKit
import SwiftUI
import WoozyMailCore
import WoozyMailGmail
import WoozyMailIMAP
import WoozyMailOutlook

/// Which add form Mail Accounts shows.
enum AccountKindChoice: String, CaseIterable, Hashable {
    case gmail = "Gmail", outlook = "Outlook", other = "Other (IMAP)"
}

/// Whether an account's last fetch worked, as the list says it.
enum AccountHealth: Equatable {
    case working
    case notReadYet
    case problem(String)
    case hidden

    var words: String {
        switch self {
        case .working: "Working"
        case .notReadYet: "Not read yet"
        case .problem(let why): why
        case .hidden: "Hidden from Woozy Mail"
        }
    }
}

/// What Mail Accounts reaches outside itself. The live app wires Google OAuth, the Keychain, Microsoft and the running mail service;
/// `offline` (tests, pictures, and the default) reaches none of them.
struct AccountServices {
    var listAccounts: @Sendable () async -> [MailAccounts.Listed]
    /// Where Outlook refresh tokens are kept, so Remove can forget them.
    var tokens: TokenStore
    var googleAuth: GoogleAuth
    var makeAuth: @Sendable (_ clientID: String, _ tenant: String) -> OutlookAuth
    /// Tells the running app: accounts to read afresh, accounts removed (their cached mail goes).
    var changed: @MainActor (_ renew: Set<String>, _ forget: Set<String>) async -> Void
    var health: @MainActor (MailAccount) -> AccountHealth
    var isWaitingToSend: @MainActor (String) -> Bool
    var open: @MainActor (URL) -> Void

    /// Nothing leaves the process: tokens in memory, Google/Microsoft unreachable, accounts.json only.
    static func offline(home: URL) -> AccountServices {
        let offlineGoogle = GoogleAuth(
            resolveClient: { nil },
            http: RefusingGoogleHTTP(),
            store: InMemoryGoogleTokenStore()
        )
        return AccountServices(listAccounts: { MailAccounts.listed(gmail: [], home: home) }, tokens: InMemoryTokenStore(),
                               googleAuth: offlineGoogle,
                               makeAuth: { OutlookAuth(clientID: $0, tenant: $1, http: RefusingHTTP(), store: InMemoryTokenStore()) },
                               changed: { _, _ in }, health: { _ in .notReadYet }, isWaitingToSend: { _ in false }, open: { _ in })
    }

    /// The real thing, for the window in the running app.
    @MainActor
    static func live(home: URL, app: AppModel) -> AccountServices {
        let currentAccounts: @Sendable () async -> [MailAccount] = { @MainActor [weak app] in
            app?.accounts ?? []
        }
        return AccountServices(
            listAccounts: {
                let current = await currentAccounts()
                return await MailAccounts.listed(home: home, whenGogFails: current)
            },
            tokens: KeychainTokenStore(), googleAuth: MailAccounts.googleAuth(home: home),
            makeAuth: { OutlookAuth(clientID: $0, tenant: $1) },
            changed: { [weak app] renew, forget in await app?.reloadAccounts(renewing: renew, forgetting: forget) },
            health: { [weak app] account in app?.health(of: account) ?? .notReadYet },
            isWaitingToSend: { [weak app] id in app?.isWaitingToSend(from: id) ?? false },
            open: { NSWorkspace.shared.open($0) })
    }
}

extension AppModel {
    /// The account's state from the last snapshot: its fetch error in plain words, else working once a sync has finished.
    func health(of account: MailAccount) -> AccountHealth {
        if let error = snapshot.accountErrors[account.id], !error.isEmpty { return .problem(error) }
        if !accounts.contains(where: { $0.id == account.id }) { return .notReadYet }
        return snapshot.lastSync != nil || snapshot.rows.contains(where: { $0.account.id == account.id }) ? .working : .notReadYet
    }
}

/// Runs nothing. Stands in for gog where nothing may be run.
struct RefusingRunner: CommandStreaming {
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        throw MailError("Nothing is run here.")
    }
    func stream(_ executable: String, _ arguments: [String], timeout: TimeInterval, output: @escaping @Sendable (String) -> Void) async throws -> ShellResult {
        throw MailError("Nothing is run here.")
    }
}

/// Sends nothing. Stands in for Microsoft where nothing may be reached.
struct RefusingHTTP: HTTPSending {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse { throw MailError("Nothing is sent from here.") }
}

/// Sends nothing. Stands in for Google where nothing may be reached.
struct RefusingGoogleHTTP: GoogleHTTPSending {
    func send(_ request: GoogleHTTPRequest) async throws -> GoogleHTTPResponse { throw MailError("Nothing is sent from here.") }
}

extension MailAccountsModel {
    func health(_ entry: MailAccounts.Listed) -> AccountHealth {
        entry.hidden ? .hidden : services.health(entry.account)
    }

    var visibleCount: Int { listed.filter { !$0.hidden }.count }

    /// A new name beside the account's dot. Blank keeps the old one.
    func rename(_ account: MailAccount, to typed: String) {
        let label = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label != account.label else { return }
        edit(account, label: label, colorIndex: nil)
    }

    func recolor(_ account: MailAccount, to index: Int) {
        guard index != account.colorIndex else { return }
        edit(account, label: nil, colorIndex: index)
    }

    private func edit(_ account: MailAccount, label: String?, colorIndex: Int?) {
        do {
            switch account.kind {
            case .gmail:
                try MailAccounts.setGmail(account.email, label: label, colorIndex: colorIndex, home: home)
            case .outlook:
                try OutlookAccounts.update(email: account.email, label: label, colorIndex: colorIndex, home: home)
            case .imap:
                guard var settings = IMAPAccounts.load(home: home).first(where: { $0.email.lowercased() == account.id }) else { return }
                if let label { settings.label = label }
                if let colorIndex { settings.colorIndex = colorIndex }
                try IMAPAccounts.upsert(settings, home: home)
            }
        } catch {
            show("Couldn't save that: \(Self.words(error))", problem: true)
            return
        }
        Task { await changed() }
    }

    /// What this account signs its mail with, as saved in accounts.json. Empty when it has none.
    func savedSignature(for account: MailAccount) -> String {
        SignatureStore(home: home).signature(for: account.id) ?? ""
    }

    /// Keeps the account's signature (blank clears it). The running app reads it afresh, so the next email, reply or forward
    /// opened from this account carries it.
    func setSignature(_ text: String, for account: MailAccount) {
        guard SignatureText.clean(text) != SignatureText.clean(savedSignature(for: account)) else { return }
        do {
            try SignatureStore(home: home).set(text, for: account.id)
        } catch {
            show("Couldn't save that signature: \(Self.words(error))", problem: true)
            return
        }
        NotificationCenter.default.post(name: .signaturesChanged, object: nil)
    }

    /// First click asks; the second removes.
    func askToRemove(_ account: MailAccount) {
        removalNote = nil
        confirmingRemoval = account.id
    }

    func keep() { confirmingRemoval = nil }

    /// True when this Gmail account was connected via native "Continue with Google" (OAuth) rather than legacy gog.
    /// Uses cached `listed` metadata first to avoid synchronous Keychain reads during SwiftUI rendering.
    func isNativeGmail(_ account: MailAccount) -> Bool {
        guard account.kind == .gmail else { return false }
        if let entry = listed.first(where: { $0.account.id == account.id }) {
            return entry.isNativeGmail
        }
        return GmailAccounts.isNative(account.email, home: home)
    }

    /// Native Gmail: signs out and clears Keychain token + accounts.json (also hiding legacy gog if still signed in there). Legacy gog Gmail: hidden here. Outlook: tokens forgotten. IMAP: password removed.
    func remove(_ account: MailAccount) {
        confirmingRemoval = nil
        guard !services.isWaitingToSend(account.id) else {
            show("An email from \(account.label) is still waiting to go. Remove it once it has been sent.", problem: true)
            return
        }
        do {
            switch account.kind {
            case .gmail:
                if isNativeGmail(account) || GmailAccounts.isNative(account.email, home: home) {
                    try GmailAccounts.removeNative(account.email, home: home)
                    let auth = services.googleAuth
                    let email = account.email
                    let accountID = account.id
                    let home = home
                    removalNote = ("Removed \(account.email). Its Google sign-in has been cleared from this Mac and its mail has left your inbox.", nil)
                    status = nil
                    Task {
                        try? await auth.signOut(email)
                        let detailed = await GmailAccounts.listDetailed(home: home)
                        if detailed.gog?.contains(where: { $0.id == accountID }) == true {
                            try? MailAccounts.setGmail(email, hidden: true, home: home)
                            self.removalNote = (
                                "Removed \(email) and cleared its native Google sign-in. gog still keeps a legacy sign-in for it, so it has been hidden from Woozy Mail. To remove it from gog too, run:",
                                "gog auth remove '\(email)'"
                            )
                        }
                        await changed(forget: [accountID])
                    }
                    return
                }
                try MailAccounts.setGmail(account.email, hidden: true, home: home)
                removalNote = ("\(account.email) is hidden from Woozy Mail and its mail has left this Mac. gog still keeps its Google sign-in, which other tools on this Mac may use. To sign it out of gog as well, run this in Terminal:",
                               "gog auth remove '\(account.email)'")
            case .outlook:
                try services.tokens.removeRefreshToken(for: account.email)
                try OutlookAccounts.remove(email: account.email, home: home)
                removalNote = ("Removed \(account.email). Its sign-in is forgotten on this Mac and its mail has left this Mac. Microsoft still lists Woozy Mail under the account's apps until you remove it there.", nil)
            case .imap:
                guard let settings = IMAPAccounts.load(home: home).first(where: { $0.email.lowercased() == account.id }) else { return }
                remove(settings)
                return
            }
        } catch {
            show("Couldn't remove it: \(Self.words(error))", problem: true)
            return
        }
        status = nil
        Task { await changed(forget: [account.id]) }
    }

    /// A hidden Gmail account comes back. gog still has its sign-in, so no browser is needed.
    func showAgain(_ account: MailAccount) {
        do {
            try MailAccounts.setGmail(account.email, hidden: false, home: home)
        } catch {
            show("Couldn't show it again: \(Self.words(error))", problem: true)
            return
        }
        removalNote = nil
        Task { await changed(renew: [account.id]) }
    }
}

/// One account in the list: dot, label (click to rename), kind, address and state; the colours, signature and Remove under it.
struct AccountRow: View {
    @Bindable var model: MailAccountsModel
    var entry: MailAccounts.Listed
    /// When true, collapses empty signatures behind a clean inline toggle so multiple accounts and the Add form fit without scrolling.
    var compactSignatures = false
    @Environment(\.ink) private var ink
    @State private var name = ""
    @State private var renaming = false
    @State private var showSignature = false
    @FocusState private var nameFocus: Bool

    private var account: MailAccount { entry.account }

    var body: some View {
        let health = model.health(entry)
        let savedSig = model.savedSignature(for: account).trimmingCharacters(in: .whitespacesAndNewlines)
        let signatureExpanded = !compactSignatures || showSignature
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Circle().fill(entry.hidden ? ink.secondary.opacity(0.4) : ink.accountDot(account)).frame(width: 9, height: 9)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    .accessibilityHidden(true)
                if renaming {
                    TextField("Name", text: $name)
                        .textFieldStyle(.plain).type(.body, .semibold)
                        .focused($nameFocus)
                        .onSubmit { finishRename() }
                        .onKeyPress(.escape) {
                            renaming = false
                            nameFocus = false
                            return .handled
                        }
                        .onChange(of: nameFocus) { _, focused in if !focused { finishRename() } }
                        .frame(maxWidth: 200)
                } else {
                    Text(account.label).type(.body, .semibold).foregroundStyle(entry.hidden ? ink.secondary : ink.primary)
                }
                Text(kindWords).type(.small).foregroundStyle(ink.secondary)
                Spacer(minLength: Space.s)
                stateWords(health)
            }
            Text(account.email).type(.note).foregroundStyle(ink.secondary).textSelection(.enabled)
                .padding(.leading, 9 + Space.s)
            if model.confirmingRemoval == account.id {
                confirm.padding(.leading, 9 + Space.s)
            } else {
                HStack(spacing: Space.m) {
                    if entry.hidden {
                        TextButton(title: "Show again", tone: .accent, help: "Shows this Gmail account in Woozy Mail again") { model.showAgain(account) }
                    } else {
                        colours
                        if compactSignatures {
                            TextButton(
                                title: showSignature ? "Hide signature" : (savedSig.isEmpty ? "Add signature" : "Edit signature"),
                                tone: .quiet,
                                help: "Edit the signature added under emails from \(account.label)"
                            ) {
                                showSignature.toggle()
                            }
                        }
                        TextButton(title: "Rename", tone: .quiet, help: "Changes the name beside its dot") {
                            name = account.label
                            renaming = true
                            nameFocus = true
                        }
                        TextButton(title: "Remove", tone: .destructive, help: removeHelp) { model.askToRemove(account) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 9 + Space.s)
                if !entry.hidden && signatureExpanded {
                    SignatureEditor(model: model, account: account, showsHelper: false)
                        .padding(.leading, 9 + Space.s)
                        .padding(.top, Space.xs)
                }
            }
        }
        .padding(.vertical, Space.s)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(account.label), \(kindWords), \(account.email), \(health.words)")
    }

    private var kindWords: String {
        switch account.kind {
        case .gmail: "Gmail"
        case .outlook: "Outlook"
        case .imap: "IMAP"
        }
    }

    private var removeHelp: String {
        switch account.kind {
        case .gmail: entry.isNativeGmail ? "Removes this Gmail account and forgets its sign-in on this Mac" : "Hides it from Woozy Mail. gog keeps its sign-in"
        case .outlook: "Forgets its sign-in on this Mac"
        case .imap: "Removes it and its saved password from this Mac"
        }
    }

    @ViewBuilder private func stateWords(_ health: AccountHealth) -> some View {
        switch health {
        case .problem(let why):
            Text(why).type(.note).foregroundStyle(ink.red).lineLimit(2).multilineTextAlignment(.trailing).frame(maxWidth: 240, alignment: .trailing)
        case .working:
            HStack(spacing: 5) {
                Circle().fill(ink.green).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(health.words).type(.small).foregroundStyle(ink.secondary)
            }
        default:
            Text(health.words).type(.small).foregroundStyle(ink.secondary)
        }
    }

    /// The theme's eight account dots; the one in use has a ring.
    private var colours: some View {
        HStack(spacing: 5) {
            ForEach(0..<ink.dots.count, id: \.self) { index in
                let chosen = ((account.colorIndex % ink.dots.count) + ink.dots.count) % ink.dots.count == index
                Button { model.recolor(account, to: index) } label: {
                    Circle().fill(ink.dots[index]).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(ink.primary, lineWidth: chosen ? 1.5 : 0).padding(-3))
                        .padding(3)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Colour \(index + 1)")
                .accessibilityLabel("Colour \(index + 1)")
                .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.horizontal, -3)
    }

    private var confirm: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(confirmWords).type(.note).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.l) {
                TextButton(title: (account.kind == .gmail && !entry.isNativeGmail) ? "Hide it" : "Remove", tone: .destructive, help: removeHelp) { model.remove(account) }
                TextButton(title: "Keep", tone: .quiet, help: "Leaves it as it is") { model.keep() }
                Spacer(minLength: 0)
            }
        }
    }

    private var confirmWords: String {
        switch account.kind {
        case .gmail:
            if entry.isNativeGmail {
                return "Remove \(account.label)? Its mail leaves this Mac's inbox and its Google sign-in is forgotten here. Adding it back means clicking Continue with Google again."
            }
            return "Hide \(account.label) from Woozy Mail? Its mail leaves this Mac's inbox. gog keeps its sign-in, so Show again brings it back without signing in."
        case .outlook: return "Remove \(account.label)? Its mail leaves this Mac's inbox and its sign-in is forgotten here. Adding it back means signing in again."
        case .imap: return "Remove \(account.label)? Its mail leaves this Mac's inbox and its app password is taken out of the Keychain."
        }
    }

    private func finishRename() {
        guard renaming else { return }
        renaming = false
        model.rename(account, to: name)
    }
}

/// The box an account's signature is written in: a few plain lines, kept when the cursor leaves it. It goes under new emails, replies
/// and forwards from the account, where it can be changed before sending.
struct SignatureEditor: View {
    @Bindable var model: MailAccountsModel
    var account: MailAccount
    var showsHelper = true
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var text = ""
    @FocusState private var focused: Bool

    private static let example = "Your name\nWhat you do, and where"

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Signature").type(.note, .semibold).foregroundStyle(ink.secondary)
            if isSnapshot {
                let shown = model.savedSignature(for: account)
                Group {
                    if shown.isEmpty { Text(Self.example).type(.body).foregroundStyle(ink.secondary) }
                    else { Text(shown).type(.body).lineSpacing(3).foregroundStyle(ink.primary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .boxField(multiline: true, minHeight: 64)
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .scrollContentBackground(.hidden)
                        .font(ink.font(.body))
                        .lineSpacing(3)
                        .foregroundStyle(ink.primary)
                        .focused($focused)
                        .accessibilityLabel("Signature for \(account.label)")
                        .padding(.horizontal, -5)
                    if text.isEmpty {
                        Text(Self.example).type(.body).foregroundStyle(ink.secondary).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .boxField(focused: focused, multiline: true, minHeight: 64)
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
            }
            if showsHelper {
                Text("Goes under new emails, replies and forwards from this account. You can change it before you send.")
                    .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
        .onAppear { text = model.savedSignature(for: account) }
        .onChange(of: focused) { _, now in if !now { model.setSignature(text, for: account) } }
        .onDisappear { model.setSignature(text, for: account) }
    }
}
