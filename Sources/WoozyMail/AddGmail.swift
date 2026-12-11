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
    private var running: Task<Void, Never>?

    private let googleAuth: GoogleAuth
    private let home: URL
    /// Every account Mail Accounts lists, hidden ones too.
    var listed: @MainActor () -> [MailAccounts.Listed] = { [] }
    /// Tells the running app to read accounts again; `renew` is the address just signed in.
    var changed: @MainActor (_ renew: Set<String>) async -> Void = { _ in }
    /// Opens the Google sign-in link in the user's browser. Only ever handed an accounts.google.com link.
    private let open: @MainActor (URL) -> Void

    init(
        googleAuth: GoogleAuth,
        home: URL,
        open: @escaping @MainActor (URL) -> Void
    ) {
        self.googleAuth = googleAuth
        self.home = home
        self.open = open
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

    /// Checks whether a Google OAuth client is configured (bundled Info.plist, imported JSON, env var, or existing gog credentials).
    func check() async {
        guard !isRunning else { return }
        state = .checking
        let ready = await googleAuth.hasClientConfig()
        state = ready ? .ready : .needsClientConfig
    }

    /// Starts one-click "Continue with Google" sign-in: opens Google in the default browser, receives the localhost callback, stores the refresh token in Keychain, and connects Gmail + Google Calendar.
    func continueWithGoogle() {
        guard canConnect else { return }
        state = .waiting(page: nil)
        let auth = googleAuth
        let home = home
        let open = open
        let changed = changed
        running = Task {
            do {
                let email = try await auth.signIn { progress in
                    Task { @MainActor [weak self] in
                        self?.handle(progress, open: open)
                    }
                }
                try GmailAccounts.addNative(email, home: home)
                await changed([email.lowercased()])
                state = .added(email)
            } catch let error as GoogleAuthError {
                switch error {
                case .missingClientConfig:
                    state = .needsClientConfig
                default:
                    state = .failed(error.localizedDescription)
                }
            } catch is CancellationError {
                state = .failed(GoogleAuthError.cancelled.localizedDescription)
            } catch {
                state = .failed(MailAccountsModel.words(error))
            }
            running = nil
        }
    }

    private func handle(_ progress: GoogleSignInProgress, open: @escaping @MainActor (URL) -> Void) {
        switch progress {
        case .openingBrowser(let url):
            state = .waiting(page: url)
            if url.scheme == "https", url.host == "accounts.google.com" {
                open(url)
            }
        case .exchangingToken:
            state = .connecting
        }
    }

    /// Stops waiting on the browser callback and closes the local loopback listener.
    func cancel() {
        running?.cancel()
    }

    func openPage() {
        guard case .waiting(let page?) = state, page.host == "accounts.google.com", page.scheme == "https" else { return }
        open(page)
    }

    /// Imports a Google Cloud Desktop OAuth `client_secret_*.json` file chosen by the user (only needed on unbundled source builds).
    func importClientJSON(from url: URL) {
        do {
            _ = try GoogleOAuthConfig.importFile(at: url, home: home)
            state = .ready
        } catch {
            state = .failed(MailAccountsModel.words(error))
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
                note("Finish signing in to Google in your browser, then come back here.", problem: false)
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
            note(words, problem: true)
        default:
            EmptyView()
        }
    }

    private var missingConfig: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            note("This local source build doesn't have a Google OAuth client bundled yet. Releases include one automatically; for local builds, import a Desktop app OAuth JSON from Google Cloud Console once:", problem: false)
            HStack(spacing: Space.m) {
                MailButton(title: "Choose Google OAuth JSON…", role: .primary, help: "Import a Desktop OAuth client_secret_*.json file") {
                    model.pickClientJSON()
                }
                TextButton(title: "Check again", tone: .accent, size: .regular, help: "Checks again for Google OAuth credentials") {
                    Task { await model.check() }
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
