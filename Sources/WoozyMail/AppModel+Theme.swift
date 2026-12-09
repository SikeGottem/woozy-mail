// The theme the app wears: which one is chosen, kept in the app's defaults (none in the demo, tests and pictures), and the command bar's entries for switching.
import Foundation

extension AppModel {
    /// Where the chosen theme's id is kept.
    static let themeKey = "theme"

    /// The theme kept in these defaults; Classic when there are none or the id is unknown.
    static func savedTheme(_ defaults: UserDefaults?) -> String { Theme.named(defaults?.string(forKey: themeKey)).id }

    var theme: Theme { Theme.named(themeID) }

    /// Wears a theme at once and remembers it.
    func setTheme(_ id: String) {
        let theme = Theme.named(id)
        themeID = theme.id
        stateDefaults?.set(theme.id, forKey: Self.themeKey)
    }

    /// Where a picked accent colour is kept.
    static let accentKey = "accent"

    /// The accent kept in these defaults, as "#RRGGBB"; nil when there is none or it doesn't read as a colour.
    static func savedAccent(_ defaults: UserDefaults?) -> String? {
        AccentColour.parse(defaults?.string(forKey: accentKey)).map(AccentColour.hex)
    }

    /// Wears a picked accent on every theme at once and remembers it; nil goes back to the theme's own colour.
    func setAccent(_ hex: String?) {
        let clean = AccentColour.parse(hex).map(AccentColour.hex)
        guard clean != accentHex else { return }
        accentHex = clean
        if let clean { stateDefaults?.set(clean, forKey: Self.accentKey) } else { stateDefaults?.removeObject(forKey: Self.accentKey) }
    }

    /// Where every theme's picked colours are kept, as JSON.
    static let themeColoursKey = "theme.colours"

    /// The colours kept in these defaults; none when there are none or they don't read.
    static func savedThemeColours(_ defaults: UserDefaults?) -> [String: ThemeColours] {
        guard let data = defaults?.data(forKey: themeColoursKey) else { return [:] }
        return (try? JSONDecoder().decode([String: ThemeColours].self, from: data)) ?? [:]
    }

    /// The colours picked for the theme worn, in one appearance.
    func colours(dark: Bool) -> ThemeColours { themeColours[ThemeColours.key(theme: themeID, dark: dark)] ?? ThemeColours() }

    /// Wears one picked colour on the theme worn, in one appearance, at once and remembers it; nil goes back to the theme's.
    func setThemeColour(_ role: ThemeColours.Role, _ hex: String?, dark: Bool) {
        let key = ThemeColours.key(theme: themeID, dark: dark)
        var colours = themeColours[key] ?? ThemeColours()
        let clean = AccentColour.parse(hex).map(AccentColour.hex)
        guard colours[role] != clean else { return }
        colours[role] = clean
        themeColours[key] = colours.isEmpty ? nil : colours
        keepThemeColours()
    }

    /// The theme worn back to its own colours in one appearance.
    func resetThemeColours(dark: Bool) {
        themeColours[ThemeColours.key(theme: themeID, dark: dark)] = nil
        keepThemeColours()
    }

    private func keepThemeColours() {
        guard let stateDefaults else { return }
        if themeColours.isEmpty { stateDefaults.removeObject(forKey: Self.themeColoursKey) }
        else if let data = try? JSONEncoder().encode(themeColours) { stateDefaults.set(data, forKey: Self.themeColoursKey) }
    }

    /// The command bar's theme entries, only once something is typed: they never crowd the bar's first list.
    func themeCommandItems(query: String) -> [CommandItem] {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return [] }
        let items = Theme.all.map { theme in
            CommandItem(id: "theme-\(theme.id)", label: "Theme: \(theme.name)", hint: theme.id == themeID ? "In use" : "",
                        action: .theme(theme.id), search: "theme look appearance colours colors")
        } + [CommandItem(id: "accent-colour", label: "Accent colour…", hint: accentHex ?? "", action: .accentColour,
                         search: "accent colour color wheel picker tint highlight theme")]
        return items.filter { "\($0.label) \($0.hint) \($0.search)".lowercased().contains(words) }
    }
}
