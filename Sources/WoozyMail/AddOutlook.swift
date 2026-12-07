// Mail Accounts' Outlook part: the Microsoft device-code sign-in from a button (the code, a link to microsoft.com/devicelogin, waiting, Cancel), the app registration's client id and tenant when accounts.json has none, and Microsoft's refusals in plain words.
import AppKit
import SwiftUI
import WoozyMailCore
import WoozyMailOutlook

@MainActor @Observable
final class AddOutlookModel {
    enum Tenant: String, CaseIterable, Hashable {
        case organizations, common, domain

        var words: String {
            switch self {
            case .organizations: "Work or school"
            case .common: "Work, school or personal"
            case .domain: "One organisation"
            }
        }
    }

    enum State: Equatable {
        case ready
        /// Asking Microsoft for a code.
        case starting
        /// The code is showing; waiting for it to be entered at Microsoft.
        case waiting(code: String, link: URL, expires: Date)
        case added(String)
        case failed(String)
    }

    /// From accounts.json. Empty until an app registration's id is pasted.
    private(set) var savedClientID = ""
    var clientID = ""
    var tenant: Tenant = .organizations
    var domain = ""
    var label = "Outlook"
    /// True while the client id and tenant are being changed (or entered the first time).
    var editingRegistration = false
    private(set) var state: State = .ready
    private var running: Task<Void, Never>?

    private let home: URL
    /// Makes the sign-in helper for a client id and tenant. The live one keeps tokens in the Keychain.
    private let makeAuth: @Sendable (_ clientID: String, _ tenant: String) -> OutlookAuth
    /// Tells the running app to read accounts again; `renew` is the mailbox just signed in.
    var changed: @MainActor (_ renew: Set<String>) async -> Void = { _ in }
    private let open: @MainActor (URL) -> Void
    private let copy: @MainActor (String) -> Void

    init(home: URL, makeAuth: @escaping @Sendable (String, String) -> OutlookAuth,
         open: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
         copy: @escaping @MainActor (String) -> Void = { text in
             NSPasteboard.general.clearContents()
             NSPasteboard.general.setString(text, forType: .string)
         }) {
        self.home = home
        self.makeAuth = makeAuth
        self.open = open
        self.copy = copy
        load()
    }

    /// Reads the client id and tenant from accounts.json.
    func load() {
        let settings = try? OutlookAccounts.load(home: home)
        savedClientID = settings?.hasClientID == true ? settings!.clientID : ""
        clientID = savedClientID
        switch settings?.tenant ?? "organizations" {
        case "organizations": tenant = .organizations
        case "common": tenant = .common
        case let other: tenant = .domain; domain = other
        }
        editingRegistration = savedClientID.isEmpty
    }

    var hasClientID: Bool { !savedClientID.isEmpty }
    var isRunning: Bool {
        switch state {
        case .starting, .waiting: true
        default: false
        }
    }

    var tenantValue: String {
        switch tenant {
        case .organizations: "organizations"
        case .common: "common"
        case .domain: domain.trimmingCharacters(in: .whitespaces).lowercased()
        }
    }

    var clientIDLooksWrong: Bool {
        !clientID.trimmingCharacters(in: .whitespaces).isEmpty && !OutlookAccounts.isClientID(clientID)
    }

    var canStart: Bool {
        !isRunning && OutlookAccounts.isClientID(clientID) && OutlookAccounts.isTenant(tenantValue)
            && !label.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Saves the client id and tenant if they changed, asks Microsoft for a code, shows it, and waits for the sign-in.
    func start() {
        guard canStart else { return }
        let id = clientID.trimmingCharacters(in: .whitespaces), tenant = tenantValue
        let name = label.trimmingCharacters(in: .whitespaces)
        do {
            try OutlookAccounts.setClient(id: id, tenant: tenant, home: home)
        } catch {
            state = .failed(MailAccountsModel.words(error))
            return
        }
        savedClientID = id
        editingRegistration = false
        state = .starting
        let auth = makeAuth(id, tenant)
        let home = home, changed = changed
        running = Task {
            do {
                let prompt = try await auth.startSignIn()
                state = .waiting(code: prompt.userCode, link: Self.safeLink(prompt.verificationURL), expires: prompt.expiresAt)
                let email = try await auth.finishSignIn(prompt)
                try OutlookAccounts.addSignedIn(email, label: name, home: home)
                await changed([email.lowercased()])
                state = .added(email)
            } catch is CancellationError {
                state = .failed("Stopped. Nothing was added.")
            } catch {
                state = Task.isCancelled ? .failed("Stopped. Nothing was added.") : .failed(Self.words(error))
            }
            running = nil
        }
    }

    func cancel() { running?.cancel() }

    func openLink() {
        guard case .waiting(_, let link, _) = state else { return }
        open(link)
    }

    func copyCode() {
        guard case .waiting(let code, _, _) = state else { return }
        copy(code)
    }

    /// Microsoft's own page, or the usual one when it named somewhere else.
    static func safeLink(_ url: URL) -> URL {
        let host = url.host?.lowercased() ?? ""
        let microsoft = host == "microsoft.com" || host.hasSuffix(".microsoft.com") || host == "login.microsoftonline.com"
        return url.scheme == "https" && microsoft ? url : URL(string: "https://microsoft.com/devicelogin")!
    }

    /// Microsoft's refusals as the person would say them.
    static func words(_ error: Error) -> String {
        guard let auth = error as? OutlookAuthError else { return MailAccountsModel.words(error) }
        switch auth {
        case .needsAdminApproval:
            return "Your university's or organisation's IT has blocked outside mail apps for this account. Only they can allow Woozy Mail. Forwarding this mail to a Gmail you've connected works instead."
        case .blockedByPolicy:
            return "This account's sign-in rules blocked the code sign-in on this Mac (it may need a managed device). Nothing here can get around that. Forwarding this mail to a Gmail you've connected works instead."
        case .codeExpired:
            return "The code ran out before it was entered. Start again for a new one."
        case .declined:
            return "The sign-in was turned down at Microsoft. Nothing was added."
        case .appSetup(let text):
            return "The app registration needs a change: \(text)"
        default:
            return auth.localizedDescription
        }
    }

    static let readmeSection = URL(string: "https://github.com/SikeGottem/woozy-mail#connect-outlook-or-microsoft-365")!
}

struct AddOutlookView: View {
    @Bindable var model: AddOutlookModel
    var focus: FocusState<MailAccountsView.Field?>.Binding
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if model.editingRegistration { registration } else { registered }
            labelled("Name in the inbox") {
                LineField(label: "Name in the inbox", text: $model.label, placeholder: "Uni", focus: focus, field: MailAccountsView.Field.outlookLabel, width: nil)
                    .disabled(model.isRunning)
            }
            HStack(spacing: Space.m) {
                MailButton(title: model.isRunning ? "Waiting for Microsoft…" : "Sign in to Outlook", busy: model.isRunning,
                           help: "Shows a code to enter at microsoft.com/devicelogin") { model.start() }
                    .disabled(!model.canStart && !model.isRunning)
                if model.isRunning {
                    TextButton(title: "Cancel", tone: .quiet, size: .regular, help: "Stops waiting. Nothing is added") { model.cancel() }
                        .padding(.leading, Space.s)
                }
                Spacer(minLength: 0)
            }
            status
        }
    }

    /// No client id yet, or Change was clicked: say honestly what is needed, and take it.
    private var registration: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if !model.hasClientID {
                note("Outlook needs a free app registration of your own in Microsoft Entra before anyone can sign in. Woozy Mail has none built in. It takes about ten minutes, once: the README's \"Connect Outlook or Microsoft 365\" walks through it.", problem: false)
                TextButton(title: "Open the steps", tone: .accent, leaves: true, help: "The README section on registering the app") {
                    NSWorkspace.shared.open(AddOutlookModel.readmeSection)
                }
            }
            labelled("Application (client) ID") {
                LineField(label: "Application (client) ID", text: $model.clientID, placeholder: "Paste it from the registration's Overview", focus: focus,
                          field: MailAccountsView.Field.clientID, width: nil, bad: model.clientIDLooksWrong)
                    .disabled(model.isRunning)
            }
            if model.clientIDLooksWrong {
                note("That isn't a client id. Copy \"Application (client) ID\" from the registration's Overview.", problem: true)
            }
            labelled("Who signs in") {
                VStack(alignment: .leading, spacing: Space.s) {
                    Picker("Who signs in", selection: $model.tenant) {
                        ForEach(AddOutlookModel.Tenant.allCases, id: \.self) { Text($0.words).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    if model.tenant == .domain {
                        LineField(label: "Organisation's domain", text: $model.domain, placeholder: "uni.example.edu", focus: focus, field: MailAccountsView.Field.domain, width: nil)
                    }
                    note(tenantWords, problem: false)
                }
            }
        }
    }

    private var tenantWords: String {
        switch model.tenant {
        case .organizations: "A university or work account. Personal Outlook.com addresses can't sign in with this."
        case .common: "Any Microsoft account, personal Outlook.com ones too. The registration must allow personal accounts."
        case .domain: "Only accounts of that one organisation. Its IT may still need to allow the app."
        }
    }

    private var registered: some View {
        HStack(spacing: Space.m) {
            note("App registration \(model.savedClientID.prefix(8))…, \(model.tenant.words.lowercased()). One setting for every Outlook account here.", problem: false)
            Spacer(minLength: 0)
            TextButton(title: "Change", tone: .accent, help: "Change the client id or who can sign in") { model.editingRegistration = true }
                .disabled(model.isRunning)
        }
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .starting:
            note("Asking Microsoft for a code…", problem: false)
        case .waiting(let code, _, _):
            VStack(alignment: .leading, spacing: Space.s) {
                note("Open microsoft.com/devicelogin, type this code, and sign in to the account you want here:", problem: false)
                HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                    Text(code)
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ink.primary)
                        .textSelection(.enabled)
                        .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
                    TextButton(title: "Copy code", tone: .accent, help: "Copies the code") { model.copyCode() }
                }
                TextButton(title: "Open microsoft.com/devicelogin", tone: .accent, leaves: true, help: "Opens Microsoft's sign-in page in your browser") { model.openLink() }
                note("Woozy Mail waits here and adds the account when you're done. It never sees your password.", problem: false)
            }
        case .added(let email):
            note("Added \(email). Its mail is being read now. Outlook has not been tried on a real mailbox yet; if something looks wrong, the line at the top of the inbox says what Microsoft answered.", problem: false)
        case .failed(let words):
            note(words, problem: true)
        case .ready:
            EmptyView()
        }
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).type(.note, .semibold).foregroundStyle(ink.secondary)
            content()
        }
    }

    private func note(_ text: String, problem: Bool) -> some View {
        Text(text).type(.note).foregroundStyle(problem ? ink.red : ink.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
