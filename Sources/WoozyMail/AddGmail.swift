// Mail Accounts' Gmail part: an address and Add Gmail account, which runs gog's own sign-in (the browser opens for Google), shows what gog is waiting on with the link it printed, can be stopped, and says plainly why it failed; when gog or its Google key is missing it shows the two setup steps instead.
import AppKit
import SwiftUI
import WoozyMailCore
import WoozyMailGmail

@MainActor @Observable
final class AddGmailModel {
    enum State: Equatable {
        /// Asking gog whether it is installed and has its Google key.
        case checking
        /// gog or its Google key is missing: the setup steps show instead of the button.
        case needsSetup(GmailAddProblem)
        case ready
        /// gog is waiting on the browser. `page` is the Google sign-in link gog printed, once it has.
        case waiting(openingBrowser: Bool, page: URL?)
        case added(String)
        case failed(String)
    }

    var address = ""
    private(set) var state: State = .checking
    private var running: Task<Void, Never>?

    private let signIn: GmailSignIn
    /// Every account Mail Accounts lists, hidden ones too: an address already there is shown again rather than signed in twice.
    var listed: @MainActor () -> [MailAccounts.Listed] = { [] }
    /// Tells the running app to read accounts again; `renew` is the address just signed in.
    var changed: @MainActor (_ renew: Set<String>) async -> Void = { _ in }
    /// Shows a hidden Gmail account again, in accounts.json.
    private let unhide: @MainActor (String) throws -> Void
    /// Opens the Google sign-in link. Only ever handed an accounts.google.com link.
    private let open: @MainActor (URL) -> Void

    init(signIn: GmailSignIn, unhide: @escaping @MainActor (String) throws -> Void, open: @escaping @MainActor (URL) -> Void) {
        self.signIn = signIn
        self.unhide = unhide
        self.open = open
    }

    var isRunning: Bool { if case .waiting = state { true } else { false } }

    var canAdd: Bool {
        switch state {
        case .ready, .added, .failed: GmailSignIn.validAddress(address) != nil
        default: false
        }
    }

    /// Whether the typed address is one that can be handed to gog, for a quiet note under the field.
    var addressLooksWrong: Bool {
        !address.trimmingCharacters(in: .whitespaces).isEmpty && GmailSignIn.validAddress(address) == nil
    }

    /// Asks gog whether it can add accounts. Called when the part shows and from Check again.
    func check() async {
        guard !isRunning else { return }
        state = .checking
        if let problem = await signIn.readiness() { state = .needsSetup(problem) } else { state = .ready }
    }

    func add() {
        guard canAdd, let typed = GmailSignIn.validAddress(address) else { return }
        let id = typed.lowercased()
        if let known = listed().first(where: { $0.account.id == id && $0.account.kind == .gmail }) {
            guard known.hidden else {
                state = .failed("\(typed) is already connected.")
                return
            }
            // gog still holds its sign-in: showing it again needs no browser.
            do {
                try unhide(id)
            } catch {
                state = .failed("Couldn't show it again: \(MailAccountsModel.words(error))")
                return
            }
            state = .added(typed)
            let changed = changed
            running = Task { await changed([id]) }
            return
        }
        state = .waiting(openingBrowser: false, page: nil)
        let signIn = signIn
        running = Task {
            do {
                let added = try await signIn.add(typed) { event in
                    Task { @MainActor [weak self] in self?.note(event) }
                }
                // A hidden mark left from before would keep it out of the inbox.
                try? unhide(added.lowercased())
                await changed([added.lowercased()])
                if listed().contains(where: { $0.account.id == added.lowercased() && !$0.hidden }) {
                    state = .added(added)
                } else {
                    state = .failed("gog finished, but \(added) isn't in its list. The browser may have signed in to a different Google account. Try again and pick \(added) there.")
                }
            } catch let problem as GmailAddProblem {
                switch problem {
                case .gogMissing, .noCredentials: state = .needsSetup(problem)
                default: state = .failed(problem.localizedDescription)
                }
            } catch {
                state = .failed(MailAccountsModel.words(error))
            }
            running = nil
        }
    }

    private func note(_ event: GmailAddProgress) {
        guard case .waiting(let opening, let page) = state else { return }
        switch event {
        case .openingBrowser: state = .waiting(openingBrowser: true, page: page)
        case .signInPage(let url): state = .waiting(openingBrowser: opening, page: url)
        }
    }

    /// Stops gog, which also closes the page it was listening on. Nothing is added.
    func cancel() {
        running?.cancel()
    }

    func openPage() {
        guard case .waiting(_, let page?) = state, page.host == "accounts.google.com", page.scheme == "https" else { return }
        open(page)
    }

    /// The commands the setup steps show, word for word from the README.
    static let installCommand = "brew install openclaw/tap/gogcli"
    static let credentialsCommand = "gog auth credentials set ~/Downloads/client_secret_*.json"
    static func addCommand(_ address: String) -> String {
        "gog auth add \(GmailSignIn.validAddress(address) ?? "you@gmail.com") --services \(GmailSignIn.services)"
    }
}

struct AddGmailView: View {
    @Bindable var model: AddGmailModel
    var focus: FocusState<MailAccountsView.Field?>.Binding
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            switch model.state {
            case .needsSetup(let problem):
                setup(problem)
            default:
                form
            }
        }
        .task { await model.check() }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Woozy Mail signs in to Gmail through gog. Your browser opens on Google's own page; Woozy Mail never sees your password.")
                .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Gmail address").type(.note, .semibold).foregroundStyle(ink.secondary)
                LineField(label: "Gmail address", text: $model.address, placeholder: "you@gmail.com", focus: focus, field: MailAccountsView.Field.gmail,
                          width: nil, bad: model.addressLooksWrong)
                    .disabled(model.isRunning)
                    .onSubmit { model.add() }
            }
            HStack(spacing: Space.m) {
                MailButton(title: model.isRunning ? "Waiting for Google…" : "Add Gmail account", busy: model.isRunning,
                           help: "Runs gog's sign-in. Your browser opens for Google") { model.add() }
                    .disabled(!model.canAdd && !model.isRunning)
                if model.isRunning {
                    TextButton(title: "Cancel", tone: .quiet, size: .regular, help: "Stops the sign-in. Nothing is added") { model.cancel() }
                        .padding(.leading, Space.s)
                }
                Spacer(minLength: 0)
            }
            status
        }
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .checking:
            note("Checking gog…", problem: false)
        case .waiting(let opening, let page):
            VStack(alignment: .leading, spacing: Space.xs) {
                note(opening || page == nil ? "Your browser will open so you can sign in to Google. Pick \(GmailSignIn.validAddress(model.address) ?? "the account") there, then come back here."
                                            : "Sign in to Google in your browser, then come back here.", problem: false)
                if page != nil {
                    TextButton(title: "No browser opened? Open Google's sign-in page", tone: .accent, leaves: true,
                               help: "Opens the sign-in page gog printed, on accounts.google.com") { model.openPage() }
                }
            }
        case .added(let address):
            note("Added \(address). Its mail is being read now.", problem: false)
        case .failed(let words):
            note(words, problem: true)
        default:
            EmptyView()
        }
    }

    private func setup(_ problem: GmailAddProblem) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            note(problem == .gogMissing ? "Gmail is read through gog, a free command-line tool, and it isn't installed yet. Two steps in Terminal, once:"
                                        : "gog is installed but has no Google sign-in key yet. Two steps, once:", problem: false)
            step(1, problem == .gogMissing ? "Install gog (with Homebrew):" : "gog is installed. (If it ever goes missing: brew install.)",
                 command: problem == .gogMissing ? AddGmailModel.installCommand : nil)
            step(2, "In a Google Cloud project, create an OAuth client of the type Desktop app, turn on the Gmail API and the Google Calendar API, download the client's JSON file, then hand it to gog:",
                 command: AddGmailModel.credentialsCommand)
            HStack(spacing: Space.m) {
                TextButton(title: "Check again", tone: .accent, size: .regular, help: "Asks gog again") { Task { await model.check() } }
                Spacer(minLength: 0)
            }
            Text("The README's \"Connect your Gmail\" has the same steps with links.")
                .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ number: Int, _ words: String, command: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text("\(number).").type(.note, .semibold).foregroundStyle(ink.secondary).monospacedDigit()
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(words).type(.note).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                if let command { TerminalCommand(text: command) }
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
