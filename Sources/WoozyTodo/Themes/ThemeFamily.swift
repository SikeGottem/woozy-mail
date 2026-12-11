// Theme families: a family decides the layout, shape and type, and the themes inside it decide only colour and scenery.
import SwiftUI

enum ThemeFamily: String, CaseIterable, Identifiable {
    case everyday, horizon, spotlight, shelves, scenes

    var id: String { rawValue }

    /// What the settings window calls the family.
    var title: String {
        switch self {
        case .everyday: "Everyday"
        case .horizon: "Horizon"
        case .spotlight: "Spotlight"
        case .shelves: "Shelves"
        case .scenes: "Scenes"
        }
    }

    /// One line on what the family's layout is.
    var blurb: String {
        switch self {
        case .everyday: "The plain, familiar list."
        case .horizon: "A clean list under a band of light."
        case .spotlight: "A big count of what's left, with each task on its own pane."
        case .shelves: "Soft rounded boxes around each group."
        case .scenes: "A big date over a living scene: weather, light and things drifting by."
        }
    }
}

extension Theme {
    /// This theme with its family's skeleton applied. Colour and scenery stay the theme's own.
    func inFamily(_ family: ThemeFamily) -> Theme {
        var t = self
        t.family = family
        switch family {
        case .everyday, .horizon:
            break
        case .spotlight:
            // Aurora's skeleton, by the same numbers.
            let accent = t.ink(dark: t.appearance.isDark(system: true), increaseContrast: false).accent
            t.type.heading = .named("HelveticaNeue-Thin", fallback: .system)
            t.type.sizes = .init(title: 28, body: 16, note: 14)
            t.type.weights = .init(regular: .regular, medium: .regular, semibold: .regular, bold: .medium)
            t.type.labelCase = .lowercase
            t.type.casesButtons = true
            t.type.tracking = .init(heading: 1.5, content: 0, chrome: 0.5)
            t.layout.groupHeaderHeight = 26
            t.layout.blockGap = 24
            t.dress.workingCard = .outlined
            t.surface.edge = .gradientRim(width: 1.25, colors: [.same(accent.opacity(0.7)), .same(accent.opacity(0.35)), .same(accent.opacity(0.08))])
            t.effects.motion = ThemeMotionStyle(.calm, hover: .glow, count: .fade)
            t.structure.header = .hero(HeroHeader(figure: .remaining, size: 52))
            t.structure.rows = .cards(CardRows(gap: 5, fill: .same(Color(red: 28 / 255, green: 34 / 255, blue: 46 / 255).opacity(0.5)), radius: 12, outline: false))
        case .shelves:
            t.type.heading = .rounded
            t.type.content = .rounded
            t.type.chrome = .rounded
            t.shape.panelRadius = 28
            t.shape.rowRadius = 12
            t.shape.cardRadius = 18
            t.shape.fieldRadius = 16
            t.shape.tick = .roundedSquare
            t.layout.gutter = 20
            t.layout.groupGap = 12
            t.structure.groups = .contained(ContainedGroups(fill: .ink(\.buttonFill), strip: nil, outline: false, radius: 18))
        case .scenes:
            // A big day-of-month over a deeper scene (`Theme.sceneBand`), a plain list below it, and a fuller tick: light swells
            // across the row, then a ring opens from the tick. Both stay inside the row. No hover glow: it is a blur, too costly on a sweep.
            let accent = t.ink(dark: t.appearance.isDark(system: true), increaseContrast: false).accent
            t.type.heading = .named("HelveticaNeue-UltraLight", fallback: .system)
            t.type.tracking = .init(heading: 1, content: 0, chrome: 0.3)
            t.layout.blockGap = 24
            t.structure.header = .hero(HeroHeader(figure: .dayOfMonth, size: 58))
            t.effects.completion = CompletionEffect(kind: .glowPulse, colors: [.same(accent)], duration: 0.85, scale: 2.2, origin: .title, clip: .row,
                                                    then: .init(kind: .ripple, delay: 0.1, duration: 0.8, colors: [.same(accent)], origin: .tick),
                                                    intensity: 1.3)
            t.effects.motion = ThemeMotionStyle(.calm, hover: HoverResponse.none, count: .fade)
        }
        return t
    }
}
