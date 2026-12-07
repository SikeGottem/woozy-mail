// Every theme the app ships, in the order the settings window lists them, with lookup by id and a fallback to the default.
import Foundation

struct ThemeRegistry {
    /// In display order.
    let themes: [Theme]
    /// What an unset or unknown stored id resolves to.
    let defaultID: String

    /// The app's own list. Add a theme here, and in its own file under Themes/. Glass is the default.
    static let standard = ThemeRegistry(themes: [.glass, .classic, .claude, .dawn, .mist, .dusk, .tide, .aurora, .midnight, .nebula, .forest, .blossom, .meadow, .dune, .frost, .hearth, .snowfall, .fireflies, .meteor, .reef, .sakura, .maple, .sunrise, .lanterns], defaultID: Theme.glass.id)

    init(themes: [Theme], defaultID: String) {
        precondition(!themes.isEmpty, "a registry needs at least one theme")
        precondition(Set(themes.map(\.id)).count == themes.count, "theme ids must be unique")
        precondition(themes.contains { $0.id == defaultID }, "the default theme must be registered")
        self.themes = themes
        self.defaultID = defaultID
    }

    var ids: [String] { themes.map(\.id) }

    /// The themes of one family, in display order.
    func themes(in family: ThemeFamily) -> [Theme] { themes.filter { $0.family == family } }

    var defaultTheme: Theme { themes.first { $0.id == defaultID } ?? themes[0] }

    func contains(_ id: String?) -> Bool { id.map { id in themes.contains { $0.id == id } } ?? false }

    /// The theme with this id, or the default when it's nil or no longer shipped.
    func theme(id: String?) -> Theme {
        guard let id, let match = themes.first(where: { $0.id == id }) else { return defaultTheme }
        return match
    }
}
