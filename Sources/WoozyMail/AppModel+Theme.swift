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

    /// The command bar's theme entries, only once something is typed: they never crowd the bar's first list.
    func themeCommandItems(query: String) -> [CommandItem] {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return [] }
        return Theme.all.map { theme in
            CommandItem(id: "theme-\(theme.id)", label: "Theme: \(theme.name)", hint: theme.id == themeID ? "In use" : "",
                        action: .theme(theme.id), search: "theme look appearance colours colors")
        }
        .filter { "\($0.label) \($0.hint) \($0.search)".lowercased().contains(words) }
    }
}
