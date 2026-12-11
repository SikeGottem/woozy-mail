// Whose mail this is: reads the saved name, sign-offs and writing style at launch, drives the 7-step FTUE studio and restart flow, and saves what setup is given. Also the two ways on when no mail account is connected yet.
import AppKit
import Foundation
import WoozyMailCore

/// The 7 guided steps of the First-Time User Experience (FTUE) studio.
enum FTUEStep: Int, CaseIterable, Hashable, Identifiable, Sendable {
    case welcome = 0
    case accounts = 1
    case voice = 2
    case look = 3
    case workspace = 4
    case focus = 5
    case ready = 6

    var id: Int { rawValue }
    var number: Int { rawValue + 1 }

    var title: String {
        switch self {
        case .welcome: "Welcome"
        case .accounts: "Accounts"
        case .voice: "Your Voice"
        case .look: "Look & Theme"
        case .workspace: "Workspace"
        case .focus: "Focus & Safety"
        case .ready: "All Set"
        }
    }

    var shortTitle: String {
        switch self {
        case .welcome: "Welcome"
        case .accounts: "Accounts"
        case .voice: "Voice"
        case .look: "Look"
        case .workspace: "Workspace"
        case .focus: "Focus"
        case .ready: "All Set"
        }
    }

    var icon: String {
        switch self {
        case .welcome: "sparkles"
        case .accounts: "at.badge.plus"
        case .voice: "signature"
        case .look: "paintpalette"
        case .workspace: "square.grid.2x2"
        case .focus: "bell.badge"
        case .ready: "checkmark.seal"
        }
    }

    var subtitle: String {
        switch self {
        case .welcome: "A calm inbox, calendar, tasks, and drafts in your voice."
        case .accounts: "Connect Gmail, Outlook, iCloud, Fastmail, or IMAP now or later."
        case .voice: "Set your name, sign-offs, and how drafted replies sound."
        case .look: "Pick a mood, theme, surface, and accent — updates live."
        case .workspace: "Choose your places, inbox layout, and calendar basics."
        case .focus: "Tune notifications, quiet hours, privacy shields, and undo send."
        case .ready: "Review your setup at a glance and dive into Woozy Mail."
        }
    }

    var isFirst: Bool { self == .welcome }
    var isLast: Bool { self == .ready }
    var next: FTUEStep? { FTUEStep(rawValue: rawValue + 1) }
    var previous: FTUEStep? { FTUEStep(rawValue: rawValue - 1) }
    var progressFraction: Double { Double(number) / Double(Self.allCases.count) }
}

/// Curated one-click writing tone presets offered during FTUE Step 3.
struct ToneStarter: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let icon: String
    let styleText: String

    static let all: [ToneStarter] = [
        ToneStarter(
            id: "warm-concise",
            title: "Warm & concise",
            icon: "sun.max",
            styleText: VoiceProfile.plainStyle
        ),
        ToneStarter(
            id: "direct-crisp",
            title: "Direct & crisp",
            icon: "bolt",
            styleText: "Clear, brisk, and straight to the point. Lead with the decision or answer in the first line. Short sentences, plain words, no small talk, no exclamation marks."
        ),
        ToneStarter(
            id: "friendly-detailed",
            title: "Friendly & detailed",
            icon: "bubble.left.and.text.bubble.right",
            styleText: "Approachable, thoughtful, and thorough. Acknowledge context briefly, lay out clear next steps, and keep a natural conversational tone without stiff corporate phrasing."
        ),
        ToneStarter(
            id: "formal-polished",
            title: "Formal & polished",
            icon: "doc.plaintext",
            styleText: "Measured, courteous, and professional. Complete sentences, crisp structure, and a respectful tone suited to clients, partners, and formal correspondence."
        ),
    ]
}

/// Navigation and replay state for the 7-step FTUE studio.
struct FTUEState: Equatable, Sendable {
    var step: FTUEStep = .welcome
    /// True when reopened manually via Restart Setup / Command Bar / Help menu (non-destructive, cancellable).
    var isReplay: Bool = false
    var visited: Set<FTUEStep> = [.welcome]

    var progressFraction: Double { step.progressFraction }

    mutating func go(to target: FTUEStep) {
        step = target
        visited.insert(target)
    }

    mutating func advance() {
        guard let next = step.next else { return }
        go(to: next)
    }

    mutating func back() {
        guard let prev = step.previous else { return }
        go(to: prev)
    }
}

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
    /// Guided 7-step FTUE wizard state when `showsThemes == false`.
    var ftue: FTUEState = FTUEState()

    init(_ profile: VoiceProfile, canCancel: Bool) {
        fullName = profile.fullName
        casual = Self.oneLine(profile.casualSignOff)
        formal = Self.oneLine(profile.formalSignOff)
        style = profile.style
        self.canCancel = canCancel
        savedFields = [fullName, casual, formal, style]
    }

    var step: FTUEStep {
        get { ftue.step }
        set { ftue.step = newValue }
    }

    var isRestarted: Bool {
        get { ftue.isReplay }
        set { ftue.isReplay = newValue }
    }

    var visitedSteps: Set<FTUEStep> {
        get { ftue.visited }
        set { ftue.visited = newValue }
    }

    var progressFraction: Double { ftue.progressFraction }

    mutating func advanceStep() { ftue.advance() }
    mutating func previousStep() { ftue.back() }
    mutating func jumpToStep(_ target: FTUEStep) { ftue.go(to: target) }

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
    /// True when the FTUE wizard is currently shown (setup != nil && !setup.showsThemes).
    var isFTUEOpen: Bool { setup != nil && setup?.showsThemes == false }

    /// At launch. A saved profile is used as it is. With none, the card opens with what this Mac's account name suggests, so
    /// the first launch is one look and one click. Restores any in-progress non-replay FTUE step, visited trail, and voice draft.
    func loadProfile(macUserName: String = NSFullUserName()) {
        guard let profileURL else { return }
        if let saved = VoiceProfile.load(from: profileURL) {
            useProfile(saved)
            return
        }
        let guess = VoiceProfile.suggested(fullName: macUserName.trimmingCharacters(in: .whitespacesAndNewlines))
        var state = SetupState(guess, canCancel: false)
        if let defaults = stateDefaults {
            if let rawStep = defaults.object(forKey: "ftue.step") as? Int,
               let restoredStep = FTUEStep(rawValue: rawStep) {
                state.ftue.step = restoredStep
            }
            if let rawVisited = defaults.array(forKey: "ftue.visited") as? [Int] {
                let steps = Set(rawVisited.compactMap(FTUEStep.init(rawValue:)))
                if !steps.isEmpty {
                    state.ftue.visited = steps.union([state.ftue.step])
                }
            } else {
                state.ftue.visited.insert(state.ftue.step)
            }
            if let draftName = defaults.string(forKey: "ftue.draft.fullName") {
                state.fullName = draftName
                if let draftCasual = defaults.string(forKey: "ftue.draft.casual") { state.casual = draftCasual }
                if let draftFormal = defaults.string(forKey: "ftue.draft.formal") { state.formal = draftFormal }
                if let draftStyle = defaults.string(forKey: "ftue.draft.style") { state.style = draftStyle }
                state.casualTouched = defaults.bool(forKey: "ftue.draft.casualTouched")
                state.formalTouched = defaults.bool(forKey: "ftue.draft.formalTouched")
            }
        }
        if state.ftue.step == .accounts { _ = accountsSettingsModel() }
        setup = state
    }

    /// Persists in-progress non-replay FTUE navigation and voice draft fields so quitting mid-setup resumes cleanly.
    func persistFTUEProgress() {
        guard isFTUEOpen, let setup, !setup.ftue.isReplay, let defaults = stateDefaults else { return }
        defaults.set(setup.ftue.step.rawValue, forKey: "ftue.step")
        defaults.set(setup.ftue.visited.map(\.rawValue).sorted(), forKey: "ftue.visited")
        if setup.isChanged || defaults.object(forKey: "ftue.draft.fullName") != nil {
            defaults.set(setup.fullName, forKey: "ftue.draft.fullName")
            defaults.set(setup.casual, forKey: "ftue.draft.casual")
            defaults.set(setup.formal, forKey: "ftue.draft.formal")
            defaults.set(setup.style, forKey: "ftue.draft.style")
            defaults.set(setup.casualTouched, forKey: "ftue.draft.casualTouched")
            defaults.set(setup.formalTouched, forKey: "ftue.draft.formalTouched")
        }
    }

    /// Clears persisted in-progress FTUE keys once setup finishes or is skipped.
    func clearFTUEProgress() {
        guard let defaults = stateDefaults else { return }
        for key in ["ftue.step", "ftue.visited", "ftue.draft.fullName", "ftue.draft.casual",
                    "ftue.draft.formal", "ftue.draft.style", "ftue.draft.casualTouched", "ftue.draft.formalTouched"] {
            defaults.removeObject(forKey: key)
        }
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

    /// Opens the 7-step FTUE wizard from Step 1, pre-populated with current saved profile & live preferences.
    /// Safe to invoke from Settings (replaces Settings sheet cleanly), Command Bar, or Help menu.
    /// Never downgrades an active non-cancellable first-launch setup into a cancellable replay.
    func restartFTUE() {
        if isFTUEOpen && setup?.canCancel == false {
            setup?.ftue = FTUEState(step: .welcome, isReplay: false)
            persistFTUEProgress()
            return
        }
        _ = accountsSettingsModel()
        let now = profileURL.flatMap { VoiceProfile.load(from: $0) } ?? currentProfile()
        var state = SetupState(now, canCancel: true)
        state.showsThemes = false
        state.ftue = FTUEState(step: .welcome, isReplay: true)
        setup = state
    }

    /// Advances to the next step within the open FTUE wizard.
    func ftueNext() {
        guard isFTUEOpen else { return }
        if setup?.ftue.step.next == .accounts { _ = accountsSettingsModel() }
        setup?.ftue.advance()
        persistFTUEProgress()
    }

    /// Steps back to the previous step within the open FTUE wizard.
    func ftueBack() {
        guard isFTUEOpen else { return }
        if setup?.ftue.step.previous == .accounts { _ = accountsSettingsModel() }
        setup?.ftue.back()
        persistFTUEProgress()
    }

    /// Jumps directly to any step within the open FTUE wizard.
    func ftueGo(to step: FTUEStep) {
        guard isFTUEOpen else { return }
        if step == .accounts { _ = accountsSettingsModel() }
        setup?.ftue.go(to: step)
        persistFTUEProgress()
    }

    /// One-click "Skip setup" on Step 1 of non-replay FTUE: saves the suggested/current profile if valid,
    /// closes FTUE, and lets the user customize anytime in Settings.
    func skipFTUE() {
        guard let setup, !setup.showsThemes, !setup.ftue.isReplay else { return }
        guard setup.canSave else {
            self.setup?.ftue.go(to: .voice)
            persistFTUEProgress()
            showToast("Add your name and sign-offs so replies sound like you.")
            return
        }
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
        stateDefaults?.set(true, forKey: "ftue.completed")
        clearFTUEProgress()
        self.setup = nil
        showToast("Setup skipped — you can customize anytime in Settings.")
    }

    /// Applies one of the curated writing tone starter presets to `setup?.style`.
    func applyToneStarter(_ starter: ToneStarter) {
        setup?.style = starter.styleText
    }

    /// Saves the profile during the FTUE flow without closing the wizard.
    @discardableResult
    func saveProfileDuringFTUE() -> Bool {
        guard let setup, setup.canSave else { return false }
        let profile = setup.profile
        if let profileURL {
            do {
                try profile.save(to: profileURL)
            } catch {
                Log.failure("setup", "the name and sign-off were not saved", error)
                showToast("Couldn't save that: \(error.localizedDescription)")
                return false
            }
        }
        useProfile(profile)
        self.setup?.markSaved()
        return true
    }

    /// Final "Open Woozy Mail" action on Step 7:
    /// - If `!setup.canSave` (first launch OR Replay Mode), jumps to `.voice` so the user can fill in their name and sign-offs.
    /// - If `setup.canSave` and (`!setup.ftue.isReplay` || `setup.isChanged`), persists `VoiceProfile` to `profileURL`,
    ///   calls `useProfile(profile)`, closes `setup = nil`, and shows a reassuring toast.
    /// - If `setup.ftue.isReplay` and `!setup.isChanged`, closes `setup = nil` without rewriting profile.json.
    func completeFTUE() {
        guard let setup, !setup.showsThemes else { return }
        if !setup.canSave {
            self.setup?.ftue.go(to: .voice)
            if !setup.ftue.isReplay { persistFTUEProgress() }
            showToast("Add your name and sign-offs so replies sound like you.")
            return
        }
        if !setup.ftue.isReplay || setup.isChanged {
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
        }
        stateDefaults?.set(true, forKey: "ftue.completed")
        if !setup.ftue.isReplay { clearFTUEProgress() }
        self.setup = nil
        showToast(setup.ftue.isReplay ? "Setup updated. You're all set!" : "You're all set! Welcome to Woozy Mail.")
    }

    /// Command bar entry for restarting first-time setup (shown only when a query matches, like themes).
    func ftueCommandItems(query: String) -> [CommandItem] {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return [] }
        let item = CommandItem(
            id: "restart-ftue",
            label: "Restart first-time setup",
            hint: "",
            action: .restartFTUE,
            search: "ftue onboarding welcome wizard setup restart tutorial walkthrough"
        )
        return "\(item.label) \(item.hint) \(item.search)".lowercased().contains(words) ? [item] : []
    }

    /// Closes Settings or a cancellable FTUE replay (Done, Esc). Writing that was typed and not saved is let go, as Cancel always did.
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
        if setup.showsThemes {
            self.setup?.markSaved()
        } else {
            clearFTUEProgress()
            self.setup = nil
        }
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
