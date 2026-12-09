// Whose mail this is: reads the saved name, sign-offs and writing style at launch, asks for them the first time, and saves what the setup card is given. Also the two ways on when no mail account is connected yet.
import AppKit
import Foundation
import WoozyMailCore

/// What the setup card holds while it is open.
struct SetupState: Equatable {
    var fullName: String
    /// On one line, as it is typed: "Cheers, Alex C".
    var casual: String
    var formal: String
    var style: String
    /// A sign-off typed by hand is left alone when the name changes; one still as suggested follows the name.
    var casualTouched = false
    var formalTouched = false
    /// False the first time, when there is nothing to go back to.
    var canCancel = false
    /// Opened as Settings (from the app menu): the theme tiles show above the name. Never on the first launch.
    var showsThemes = false
    /// Opened from the command bar's Accent colour…: the card brings that row into view.
    var atAccent = false
    /// The fields as they were saved, so Settings' Writing page knows whether Save has anything to save and Cancel anything to undo.
    private(set) var savedFields: [String]

    init(_ profile: VoiceProfile, canCancel: Bool) {
        fullName = profile.fullName
        casual = Self.oneLine(profile.casualSignOff)
        formal = Self.oneLine(profile.formalSignOff)
        style = profile.style
        self.canCancel = canCancel
        savedFields = [fullName, casual, formal, style]
    }

    /// Something typed differs from what is saved.
    var isChanged: Bool { [fullName, casual, formal, style] != savedFields }

    /// The fields back as they were saved (Settings' Writing page, Cancel).
    mutating func revert() {
        fullName = savedFields[0]; casual = savedFields[1]; formal = savedFields[2]; style = savedFields[3]
        casualTouched = false; formalTouched = false
    }

    /// What is typed now is what is saved.
    mutating func markSaved() { savedFields = [fullName, casual, formal, style] }

    /// "Cheers,\nAlex C" as "Cheers, Alex C".
    static func oneLine(_ signOff: String) -> String { signOff.replacingOccurrences(of: ",\n", with: ", ").replacingOccurrences(of: "\n", with: " ") }
    /// "Cheers, Alex C" as "Cheers,\nAlex C": the name goes on its own line after the first comma. With no comma it stays one line.
    static func twoLines(_ typed: String) -> String {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comma = text.firstIndex(of: ",") else { return text }
        let name = text[text.index(after: comma)...].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? String(text[...comma]) : "\(text[...comma])\n\(name)"
    }

    /// The name changed: sign-offs nobody typed follow it.
    mutating func nameChanged() {
        let suggested = VoiceProfile.suggested(fullName: fullName)
        if !casualTouched { casual = Self.oneLine(suggested.casualSignOff) }
        if !formalTouched { formal = Self.oneLine(suggested.formalSignOff) }
    }

    var canSave: Bool {
        !fullName.trimmingCharacters(in: .whitespaces).isEmpty && !casual.trimmingCharacters(in: .whitespaces).isEmpty
            && !formal.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The profile these fields make.
    var profile: VoiceProfile {
        var made = VoiceProfile.suggested(fullName: fullName.trimmingCharacters(in: .whitespacesAndNewlines))
        made.casualSignOff = Self.twoLines(casual)
        made.formalSignOff = Self.twoLines(formal)
        let written = style.trimmingCharacters(in: .whitespacesAndNewlines)
        made.style = written.isEmpty ? VoiceProfile.plainStyle : written
        return made
    }
}

extension AppModel {
    /// At launch. A saved profile is used as it is. With none, the card opens with what this Mac's account name suggests, so
    /// the first launch is one look and one click.
    func loadProfile(macUserName: String = NSFullUserName()) {
        guard let profileURL else { return }
        if let saved = VoiceProfile.load(from: profileURL) {
            useProfile(saved)
            return
        }
        let guess = VoiceProfile.suggested(fullName: macUserName.trimmingCharacters(in: .whitespacesAndNewlines))
        setup = SetupState(guess, canCancel: false)
    }

    /// Settings, from ⌘, (and the app menu), the rail's gear and the command bar: on the page last on show this session, or on
    /// `page`. Accent colour… lands on Appearance with the accent row in view. Already open, it turns to that page; over the
    /// first launch's question it does nothing.
    func openSetup(atAccent: Bool = false, page: SettingsPage? = nil) {
        let target = atAccent ? SettingsPage.appearance : page
        if let open = setup {
            guard open.showsThemes else { return }
            if let target { settingsPage = target }
            setup?.atAccent = atAccent
            return
        }
        if let target { settingsPage = target }
        // The Accounts page's model, made now rather than while Settings is being drawn.
        _ = accountsSettingsModel()
        let now = profileURL.flatMap { VoiceProfile.load(from: $0) } ?? currentProfile()
        setup = SetupState(now, canCancel: true)
        setup?.showsThemes = true
        setup?.atAccent = atAccent
    }

    /// Closes Settings (Done, Esc). Writing that was typed and not saved is let go, as Cancel always did.
    func cancelSetup() {
        guard setup?.canCancel == true else { return }
        setup = nil
    }

    /// Settings' Writing page, Cancel: the name, sign-offs and style go back to what is saved, and Settings stays open.
    func revertSetup() { setup?.revert() }

    /// Save on the card: kept in the app's own folder, and used from the next reply on. Replies already written keep their words.
    /// The first launch's card closes; Settings stays open on its Writing page.
    func saveSetup() {
        guard let setup, setup.canSave else { return }
        let profile = setup.profile
        if let profileURL {
            do {
                try profile.save(to: profileURL)
            } catch {
                Log.failure("setup", "the name and sign-off were not saved", error)
                showToast("Couldn't save that: \(error.localizedDescription)")
                return
            }
        }
        useProfile(profile)
        if setup.showsThemes { self.setup?.markSaved() } else { self.setup = nil }
        showToast("Saved. Replies are signed \(SetupState.oneLine(profile.casualSignOff)).")
    }

    // MARK: No mail account yet

    /// True when the app is live and no mail account is connected: the reading pane then says how to connect one.
    var needsAccount: Bool { snapshot.accountErrors[LaunchingMailService.noAccountsKey] != nil }

    /// Where the steps for connecting Gmail are written.
    static let setupGuide = URL(string: "https://github.com/SikeGottem/woozy-mail#connect-your-gmail")!

    func openSetupGuide() { openURL(Self.setupGuide) }

    /// Opens the app again on made-up mail, with nothing connected, and closes this one. To come back, quit and open it as usual.
    func lookAroundWithSampleMail() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--demo"]
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { opened, error in
            DispatchQueue.main.async { [weak self] in
                if opened != nil {
                    NSApp.terminate(nil)
                } else {
                    Log.failure("setup", "the sample-mail copy did not open", error)
                    self?.showToast("Couldn't open the sample mail.")
                }
            }
        }
    }
}
