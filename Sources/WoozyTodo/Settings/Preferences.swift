// The app's typed preferences: every Settings switch as one value, stored in the app's own UserDefaults, observable, and applied live.
import Foundation
import Observation
import WoozyTodoCore

/// Text size: scales the theme's type sizes. Standard is the theme exactly as drawn.
enum TextSize: String, CaseIterable, Equatable, Sendable {
    case small, standard, large

    var title: String {
        switch self {
        case .small: "Small"
        case .standard: "Standard"
        case .large: "Large"
        }
    }

    var factor: CGFloat {
        switch self {
        case .small: 0.92
        case .standard: 1
        case .large: 1.1
        }
    }
}

/// Light or dark, or whichever the Mac is in.
enum AppearanceChoice: String, CaseIterable, Equatable, Sendable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: "Match system"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// Where each preference is kept. Keep panel open and the theme keep the keys they have always had.
enum PreferenceKey: String, CaseIterable {
    case themeID = "theme"
    case textSize
    case appearance
    case showRing = "pillShowRing"
    case showLiveTimer = "pillShowLiveTimer"
    case lateNightMode = "pillLateNightMode"
    case eventStates = "pillEventStates"
    case doneElsewhere = "pillDoneElsewhere"
    case openEverythingElse = "listOpenEverythingElse"
    case showSuggested = "listShowSuggested"
    case showProjectDots = "listShowProjectDots"
    case nestSubtasks = "listNestSubtasks"
    case keepOpen = "keepPanelOpen"
    case optionSpace = "behaviourOptionSpace"
    case completionSound = "behaviourCompletionSound"
    case themeAnimations = "appearanceThemeAnimations"
}

/// Every preference's value. The defaults are today's behaviour, except the theme, which is Glass.
struct PreferenceValues: Equatable, Sendable {
    var themeID: String?
    var textSize: TextSize = .standard
    var appearance: AppearanceChoice = .system
    var showRing = true
    var showLiveTimer = true
    var lateNightMode = true
    var eventStates = true
    var doneElsewhere = true
    var openEverythingElse = true
    var showSuggested = true
    var showProjectDots = true
    var nestSubtasks = true
    var keepOpen = false
    var optionSpace = true
    var completionSound = false
    /// The theme's ambient motion (drifting scenery) and completion effects. Off draws still frames and plays no effects.
    var themeAnimations = true

    static let defaults = PreferenceValues()

    /// What the pre-layout code (row widths) reads, kept equal to the live preferences by `Preferences`. Main-thread state, like `Theme.active`.
    nonisolated(unsafe) static var active = PreferenceValues()

    var pillOptions: PillOptions {
        PillOptions(showRing: showRing, showLiveTimer: showLiveTimer, lateNightMode: lateNightMode, eventStates: eventStates, doneElsewhere: doneElsewhere)
    }

    /// What's stored, with anything missing or unreadable at its default.
    init(defaults store: UserDefaults? = nil) {
        guard let store else { return }
        func flag(_ key: PreferenceKey, _ fallback: Bool) -> Bool { (store.object(forKey: key.rawValue) as? Bool) ?? fallback }
        themeID = store.string(forKey: PreferenceKey.themeID.rawValue)
        textSize = store.string(forKey: PreferenceKey.textSize.rawValue).flatMap(TextSize.init(rawValue:)) ?? .standard
        appearance = store.string(forKey: PreferenceKey.appearance.rawValue).flatMap(AppearanceChoice.init(rawValue:)) ?? .system
        showRing = flag(.showRing, true)
        showLiveTimer = flag(.showLiveTimer, true)
        lateNightMode = flag(.lateNightMode, true)
        eventStates = flag(.eventStates, true)
        doneElsewhere = flag(.doneElsewhere, true)
        openEverythingElse = flag(.openEverythingElse, true)
        showSuggested = flag(.showSuggested, true)
        showProjectDots = flag(.showProjectDots, true)
        nestSubtasks = flag(.nestSubtasks, true)
        keepOpen = flag(.keepOpen, false)
        optionSpace = flag(.optionSpace, true)
        completionSound = flag(.completionSound, false)
        themeAnimations = flag(.themeAnimations, true)
    }

    /// Writes only what differs from `old`, so a preference he has never touched stays unwritten.
    func write(to store: UserDefaults, changedFrom old: PreferenceValues) {
        func put(_ key: PreferenceKey, _ value: Any?, if changed: Bool) {
            guard changed else { return }
            if let value { store.set(value, forKey: key.rawValue) } else { store.removeObject(forKey: key.rawValue) }
        }
        put(.themeID, themeID, if: themeID != old.themeID)
        put(.textSize, textSize.rawValue, if: textSize != old.textSize)
        put(.appearance, appearance.rawValue, if: appearance != old.appearance)
        put(.showRing, showRing, if: showRing != old.showRing)
        put(.showLiveTimer, showLiveTimer, if: showLiveTimer != old.showLiveTimer)
        put(.lateNightMode, lateNightMode, if: lateNightMode != old.lateNightMode)
        put(.eventStates, eventStates, if: eventStates != old.eventStates)
        put(.doneElsewhere, doneElsewhere, if: doneElsewhere != old.doneElsewhere)
        put(.openEverythingElse, openEverythingElse, if: openEverythingElse != old.openEverythingElse)
        put(.showSuggested, showSuggested, if: showSuggested != old.showSuggested)
        put(.showProjectDots, showProjectDots, if: showProjectDots != old.showProjectDots)
        put(.nestSubtasks, nestSubtasks, if: nestSubtasks != old.nestSubtasks)
        put(.keepOpen, keepOpen, if: keepOpen != old.keepOpen)
        put(.optionSpace, optionSpace, if: optionSpace != old.optionSpace)
        put(.completionSound, completionSound, if: completionSound != old.completionSound)
        put(.themeAnimations, themeAnimations, if: themeAnimations != old.themeAnimations)
    }
}

/// The live preferences. Reads and writes go to the app's own UserDefaults (a test instance's stay its own); a write from anywhere else
/// (`defaults write`, another process) is heard and applied at once. With no store it only remembers, for stills and tests.
@MainActor
@Observable
final class Preferences {
    private(set) var values: PreferenceValues

    @ObservationIgnored let defaults: UserDefaults?
    @ObservationIgnored private var watchers: [DefaultsKeyWatcher] = []
    @ObservationIgnored private var listeners: [(PreferenceValues, PreferenceValues) -> Void] = []

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        values = PreferenceValues(defaults: defaults)
        PreferenceValues.active = values
        guard let defaults else { return }
        watchers = PreferenceKey.allCases.map { key in
            DefaultsKeyWatcher(defaults: defaults, key: key.rawValue) { [weak self] in self?.reload() }
        }
    }

    /// Told with the old and new values after any change, however it came about.
    func onChange(_ listener: @escaping (_ old: PreferenceValues, _ new: PreferenceValues) -> Void) {
        listeners.append(listener)
    }

    /// Changes values and stores them. Observers hear it, and so do the views and the model reading them.
    func update(_ change: (inout PreferenceValues) -> Void) {
        var new = values
        change(&new)
        apply(new, storing: true)
    }

    /// Back to the defaults: the stored values are removed, so what's left is exactly what an untouched install has.
    func resetToDefaults() {
        if let defaults { for key in PreferenceKey.allCases { defaults.removeObject(forKey: key.rawValue) } }
        apply(.defaults, storing: false)
    }

    /// Reads the store again. Called by the key watchers.
    func reload() {
        guard let defaults else { return }
        apply(PreferenceValues(defaults: defaults), storing: false)
    }

    private func apply(_ new: PreferenceValues, storing: Bool) {
        let old = values
        guard new != old else { return }
        if storing, let defaults { new.write(to: defaults, changedFrom: old) }
        values = new
        PreferenceValues.active = new
        for listener in listeners { listener(old, new) }
    }
}

/// Key-value observation of one preference, which also hears writes from other processes to the same domain.
final class DefaultsKeyWatcher: NSObject {
    private let defaults: UserDefaults
    private let key: String
    private let changed: @MainActor () -> Void

    init(defaults: UserDefaults, key: String, changed: @escaping @MainActor () -> Void) {
        self.defaults = defaults
        self.key = key
        self.changed = changed
        super.init()
        defaults.addObserver(self, forKeyPath: key, options: [.new], context: nil)
    }

    deinit { defaults.removeObserver(self, forKeyPath: key) }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        guard keyPath == key else { return }
        let changed = changed
        if Thread.isMainThread {
            MainActor.assumeIsolated { changed() }
        } else {
            DispatchQueue.main.async { changed() }
        }
    }
}
