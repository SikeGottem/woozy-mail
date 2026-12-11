// Mail Accounts' Gmail part: one-click "Continue with Google" OAuth sign-in that connects both Gmail and Google Calendar natively with no external tools or Terminal steps.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WoozyMailCore
import WoozyMailGmail

@MainActor @Observable
final class AddGmailModel {
    enum State: Equatable {
        /// Checking whether a Google OAuth client is available.
        case checking
        /// Source build without a bundled Google OAuth client: offers a one-click JSON file picker.
        case needsClientConfig
        case ready
        /// Browser is open on Google's sign-in page; waiting for the loopback callback.
        case waiting(page: URL?)
        /// Browser returned the authorization code; finishing token exchange and reading account email.
        case connecting
        case added(String)
        case failed(String)
    }

    private(set) var state: State = .checking
    /// Inline error shown while staying on `.needsClientConfig` so the user can retry picking a JSON file without losing the picker.
    private(set) var configError: String?
    private var running: Task<Void, Never>?
    private var attemptID: UInt64 = 0

    private let googleAuth: GoogleAuth
    private let home: URL
    /// Every account Mail Accounts lists, hidden ones too.
    var listed: @MainActor () -> [MailAccounts.Listed] = { [] }
    /// Tells the running app to read accounts again; `renew` is the address just signed in.
    var changed: @MainActor (_ renew: Set<String>) async -> Void = { _ in }
    /// Opens the Google sign-in link in the user's browser. Only ever handed an accounts.google.com link.
    private let open: @MainActor (URL) -> Void
    /// Brings Woozy Mail back to the front once Google redirects back to the local callback server.
    private let refocus: @MainActor () -> Void

    init(
        googleAuth: GoogleAuth,
        home: URL,
        open: @escaping @MainActor (URL) -> Void,
        refocus: @escaping @MainActor () -> Void = { NSApp?.activate(ignoringOtherApps: true) }
    ) {
        self.googleAuth = googleAuth
        self.home = home
        self.open = open
        self.refocus = refocus
    }

    var isRunning: Bool {
        switch state {
        case .waiting, .connecting: return true
        default: return false
        }
    }

    var canConnect: Bool {
        switch state {
        case .ready, .added, .failed: return true
        default: return false
        }
    }

    var hasUserOAuthOverride: Bool {
        GoogleOAuthConfig.hasUserOverride(home: home)
    }

    /// Checks whether a Google OAuth client is configured (bundled Info.plist, imported JSON, env var, or existing gog credentials).
    func check() async {
        guard !isRunning else { return }
        configError = nil
        state = .checking
        let ready = await googleAuth.hasClientConfig()
        state = ready ? .ready : .needsClientConfig
    }

    /// Starts one-click "Continue with Google" sign-in: opens Google in the default browser, receives the localhost callback, stores the refresh token in Keychain, and connects Gmail + Google Calendar.
    func continueWithGoogle() {
        guard canConnect else { return }
        configError = nil
        attemptID &+= 1
        let currentAttempt = attemptID
        state = .waiting(page: nil)
        let auth = googleAuth
        let home = home
        let open = open
        let changed = changed
        let refocus = refocus
        running = Task {
            do {
                let email = try await auth.signIn { progress in
                    Task { @MainActor [weak self] in
                        self?.handle(progress, attempt: currentAttempt, open: open, refocus: refocus)
                    }
                }
                guard self.attemptID == currentAttempt else { return }
                try GmailAccounts.addNative(email, home: home)
                await changed([email.lowercased()])
                guard self.attemptID == currentAttempt else { return }
                refocus()
                state = .added(email)
            } catch let error as GoogleAuthError {
                guard self.attemptID == currentAttempt else { return }
                switch error {
                case .missingClientConfig:
                    state = .needsClientConfig
                default:
                    state = .failed(error.localizedDescription)
                }
            } catch is CancellationError {
                guard self.attemptID == currentAttempt else { return }
                state = .failed(GoogleAuthError.cancelled.localizedDescription)
            } catch {
                guard self.attemptID == currentAttempt else { return }
                state = .failed(MailAccountsModel.words(error))
            }
            if self.attemptID == currentAttempt {
                running = nil
            }
        }
    }

    private func handle(
        _ progress: GoogleSignInProgress,
        attempt: UInt64,
        open: @escaping @MainActor (URL) -> Void,
        refocus: @escaping @MainActor () -> Void
    ) {
        guard attemptID == attempt, running != nil else { return }
        switch progress {
        case .openingBrowser(let url):
            state = .waiting(page: url)
            if GoogleAuth.isAllowedAuthorizationURL(url) {
                open(url)
            }
        case .exchangingToken:
            state = .connecting
            refocus()
        }
    }

    /// Stops waiting on the browser callback and closes the local loopback listener immediately.
    func cancel() {
        attemptID &+= 1
        let active = running
        running = nil
        active?.cancel()
        if isRunning {
            state = .failed(GoogleAuthError.cancelled.localizedDescription)
        }
    }

    func openPage() {
        guard case .waiting(let page?) = state, GoogleAuth.isAllowedAuthorizationURL(page) else { return }
        open(page)
    }

    /// Imports a Google Cloud Desktop OAuth `client_secret_*.json` file chosen by the user.
    func importClientJSON(from url: URL) {
        do {
            _ = try GoogleOAuthConfig.importFile(at: url, home: home)
            configError = nil
            state = .ready
        } catch {
            let msg = MailAccountsModel.words(error)
            configError = msg
            state = .needsClientConfig
        }
    }

    /// Removes the local `<home>/google-oauth.json` override so any bundled release config takes over again.
    func resetClientConfig() {
        do {
            try GoogleOAuthConfig.removeOverride(home: home)
            configError = nil
            Task { await check() }
        } catch {
            configError = MailAccountsModel.words(error)
        }
    }

    func pickClientJSON() {
        let panel = NSOpenPanel()
        panel.title = "Choose Google OAuth Client JSON"
        panel.message = "Select the Desktop app client_secret_*.json file downloaded from Google Cloud Console."
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importClientJSON(from: url)
    }
}

struct AddGmailView: View {
    @Bindable var model: AddGmailModel
    var focus: FocusState<MailAccountsView.Field?>.Binding
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            switch model.state {
            case .needsClientConfig:
                missingConfig
            default:
                continueView
            }
        }
        .task { await model.check() }
    }

    private var continueView: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Connect Gmail and Google Calendar in one step. Your browser opens on Google's sign-in page — Woozy Mail never sees your password.")
                .type(.note)
                .foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Space.m) {
                continueWithGoogleButton
                if model.isRunning {
                    TextButton(title: "Cancel", tone: .quiet, size: .regular, help: "Stops waiting for Google sign-in") {
                        model.cancel()
                    }
                    .padding(.leading, Space.s)
                }
                Spacer(minLength: 0)
            }

            status
        }
    }

    private var continueWithGoogleButton: some View {
        let label: String
        switch model.state {
        case .waiting: label = "Waiting for Google…"
        case .connecting: label = "Connecting account…"
        default: label = "Continue with Google"
        }
        return MailButton(
            title: label,
            icon: model.isRunning ? nil : "g.circle.fill",
            role: .primary,
            busy: model.isRunning,
            help: "Opens Google's sign-in page in your browser to connect Gmail and Google Calendar"
        ) {
            model.continueWithGoogle()
        }
        .disabled(!model.canConnect && !model.isRunning)
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .checking:
            note("Checking Google sign-in…", problem: false)
        case .waiting(let page):
            VStack(alignment: .leading, spacing: Space.xs) {
                note("Finish signing in to Google in your browser, then come back here. If Google shows an \"Access blocked\" (403) screen, click Cancel and make sure your account is listed under Test Users in Google Cloud Console.", problem: false)
                if page != nil {
                    TextButton(title: "Browser didn't open? Open Google sign-in", tone: .accent, leaves: true,
                               help: "Opens Google's sign-in page on accounts.google.com") {
                        model.openPage()
                    }
                }
            }
        case .connecting:
            note("Finishing sign-in and saving tokens to your Mac's Keychain…", problem: false)
        case .added(let address):
            note("Connected \(address). Your Gmail and Google Calendar are syncing now.", problem: false)
        case .failed(let words):
            VStack(alignment: .leading, spacing: Space.xs) {
                note(words, problem: true)
                if words.localizedCaseInsensitiveContains("in 5 minutes") || words.localizedCaseInsensitiveContains("nothing came back") {
                    note("If Google showed an \"Access blocked\" screen in your browser, add this email under Audience -> Test Users (or publish the OAuth consent screen) in Google Cloud Console.", problem: false)
                }
                if model.hasUserOAuthOverride || words.localizedCaseInsensitiveContains("oauth client") || words.localizedCaseInsensitiveContains("redirect_uri_mismatch") || words.localizedCaseInsensitiveContains("invalid_client") {
                    HStack(spacing: Space.m) {
                        TextButton(title: "Replace OAuth JSON…", tone: .accent, size: .compact,
                                   help: "Import a different Desktop app client_secret_*.json file") {
                            model.pickClientJSON()
                        }
                        if model.hasUserOAuthOverride {
                            TextButton(title: "Reset custom OAuth JSON", tone: .quiet, size: .compact,
                                       help: "Removes your local google-oauth.json override so bundled credentials are used") {
                                model.resetClientConfig()
                            }
                        }
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    private var missingConfig: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            note("This local source build doesn't have a Google OAuth client bundled yet. Releases include one automatically; for local builds, import a Desktop app OAuth JSON from Google Cloud Console once:", problem: false)
            if let error = model.configError {
                note(error, problem: true)
            }
            HStack(spacing: Space.m) {
                MailButton(title: "Choose Google OAuth JSON…", role: .primary, help: "Import a Desktop OAuth client_secret_*.json file") {
                    model.pickClientJSON()
                }
                TextButton(title: "Check again", tone: .accent, size: .regular, help: "Checks again for Google OAuth credentials") {
                    Task { await model.check() }
                }
                if model.hasUserOAuthOverride {
                    TextButton(title: "Reset override", tone: .quiet, size: .regular, help: "Removes your local google-oauth.json override") {
                        model.resetClientConfig()
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func note(_ text: String, problem: Bool) -> some View {
        Text(text).type(.note).foregroundStyle(problem ? ink.red : ink.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A command to type in Terminal: monospaced, selectable, on the card wash.
struct TerminalCommand: View {
    var text: String
    @Environment(\.ink) private var ink

    var body: some View {
        Text(text)
            .font(.system(size: TypeStyle.note.size, design: .monospaced))
            .foregroundStyle(ink.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xs)
            .background(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).fill(ink.card))
    }
}
