// The current theme, observable: chosen and sized through the app's Preferences, and applied live with a short crossfade.
import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class ThemeStore {
    static let key = PreferenceKey.themeID.rawValue

    /// What every view draws with: the chosen theme at the chosen text size. Changes only through the preferences.
    private(set) var theme: Theme
    /// Step 6: a switch to a theme with its own arrival (a wipe, an iris...), while it plays. Nil the rest of the time.
    private(set) var arrival: ThemeArrivalState?

    @ObservationIgnored let preferences: Preferences
    @ObservationIgnored let registry: ThemeRegistry
    /// Told after the theme has changed, so measured sizes can be worked out again in the new type.
    @ObservationIgnored var onChange: ((Theme) -> Void)?

    /// With no preferences given, the app's store is read and written directly, as before.
    convenience init(defaults: UserDefaults, registry: ThemeRegistry = .standard) {
        self.init(preferences: Preferences(defaults: defaults), registry: registry)
    }

    init(preferences: Preferences, registry: ThemeRegistry = .standard) {
        self.preferences = preferences
        self.registry = registry
        theme = Self.effective(preferences.values, registry: registry)
        Theme.active = theme
        // A write from anywhere, the settings window or `defaults write`, restyles at once.
        preferences.onChange { [weak self] _, _ in self?.reload() }
    }

    private static func effective(_ values: PreferenceValues, registry: ThemeRegistry) -> Theme {
        let theme = registry.theme(id: values.themeID).scaled(by: values.textSize.factor)
        // Test-only, for the performance harness: a shipped theme in another family's skeleton (Scenes has no shipped theme yet).
        let environment = ProcessInfo.processInfo.environment
        if environment["WOOZY_TODO_DB"] != nil, let raw = environment["WOOZY_TODO_TEST_FAMILY"], let family = ThemeFamily(rawValue: raw) {
            return theme.inFamily(family)
        }
        return theme
    }

    /// The chosen theme's id. Setting an id that isn't shipped chooses the default.
    var themeID: String {
        get { registry.theme(id: preferences.values.themeID).id }
        set {
            let chosen = registry.theme(id: newValue)
            preferences.update { $0.themeID = chosen.id }
            reload()
        }
    }

    var textSize: TextSize {
        get { preferences.values.textSize }
        set {
            preferences.update { $0.textSize = newValue }
            reload()
        }
    }

    /// Takes whatever the preferences say now.
    func reload() {
        apply(Self.effective(preferences.values, registry: registry))
    }

    private func apply(_ new: Theme) {
        guard new != theme else { return }
        beginArrival(from: theme, to: new)
        // First, so measuring and motion already speak the new theme when the views re-render.
        Theme.active = new
        // Colours and fills cross-fade, and anything a theme draws differently fades between its two forms. Under Reduce Motion it's a
        // plain short fade, which is all a fade ever is.
        withAnimation(Motion.themeChange) { theme = new }
        onChange?(new)
    }

    /// A different theme with its own arrival covers the stage with the old one's surface and uncovers the new one. Only between two
    /// themes (a text size change is the same theme), never under Reduce Motion or with theme animations off.
    private func beginArrival(from old: Theme, to new: Theme) {
        guard new.id != old.id, new.effects.arrival != .crossfade, !Motion.reduce, preferences.values.themeAnimations else {
            arrival = nil
            return
        }
        let state = ThemeArrivalState(from: old, style: new.effects.arrival, started: Date(), token: UUID(), dark: Self.systemIsDark)
        arrival = state
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(state.style.duration * 1000) + 60))
            guard let self, self.arrival?.token == state.token else { return }
            self.arrival = nil
        }
    }
}
