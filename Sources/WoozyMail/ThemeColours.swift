// Colours of your own on any theme: the four colours a person can pick for a theme in one appearance (background, panels, text, accent), how they are kept, and the pure recolouring that lays them over the theme's ink while keeping every word readable.
import SwiftUI

/// The colours picked for one theme in one appearance, each "#RRGGBB" or nil for the theme's own.
struct ThemeColours: Codable, Equatable, Sendable {
    var background: String?
    var panels: String?
    var text: String?
    var accent: String?

    enum Role: String, CaseIterable, Sendable {
        case background, panels, text, accent

        var title: String {
            switch self {
            case .background: "Background"
            case .panels: "Panels"
            case .text: "Text"
            case .accent: "Accent"
            }
        }
    }

    subscript(role: Role) -> String? {
        get {
            switch role {
            case .background: background
            case .panels: panels
            case .text: text
            case .accent: accent
            }
        }
        set {
            switch role {
            case .background: background = newValue
            case .panels: panels = newValue
            case .text: text = newValue
            case .accent: accent = newValue
            }
        }
    }

    var isEmpty: Bool { background == nil && panels == nil && text == nil && accent == nil }

    /// Where one theme's colours for one appearance are kept: a theme is recoloured for light and for dark apart, since a
    /// white panel picked in light would be wrong in dark.
    static func key(theme: String, dark: Bool) -> String { dark ? "\(theme).dark" : theme }
}

extension EnvironmentValues {
    /// Every theme's picked colours, by `ThemeColours.key`.
    @Entry var themeColours: [String: ThemeColours] = [:]
}

extension MailInk {
    /// This ink with a picked background, panels and text laid over the theme's. Words are kept readable: a picked text
    /// colour is moved in lightness only as far as it needs to clear 4.5:1 on the panels and the background, the quiet
    /// colours (notes, rules, washes) are rebuilt from it, and red, amber, green and the dots are moved the same way. The
    /// accent is not set here. With none of the three picked, the ink is returned unchanged.
    func recoloured(_ colours: ThemeColours) -> MailInk {
        let pickedGround = AccentColour.parse(colours.background)
        let pickedPanel = AccentColour.parse(colours.panels)
        let pickedText = AccentColour.parse(colours.text)
        guard pickedGround != nil || pickedPanel != nil || pickedText != nil else { return self }
        typealias RGBA = Contrast.RGBA
        let white = RGBA(1, 1, 1)
        var ink = self

        // A theme with a flood prints its list pane in the flood's ink: there the background picked is the flood's, and the
        // words on it are the flood's own, so only the panels hold this ink's text.
        let flood = style.flood
        let panel = pickedPanel ?? RGBA(paper).over(white)
        func worst(_ colour: RGBA, on surfaces: [RGBA]) -> Double { surfaces.map { Contrast.ratio(colour, on: $0) }.min() ?? 21 }
        let dark = panel.luminance < 0.18

        // Text: as picked if it reads on the panels, else moved in lightness until it does (black or white if nothing between
        // does). The panels decide, since the email is read there.
        var text = pickedText ?? RGBA(primary).over(panel)
        text = RGBA(text.r, text.g, text.b)
        if pickedText == nil, Contrast.ratio(text, on: panel) < 4.5 {
            // The theme's own words don't read on the picked panels: plain near-white or near-black, not a grey that only
            // just clears the floor.
            text = dark ? RGBA(0.95, 0.95, 0.96) : RGBA(0.09, 0.09, 0.1)
        } else if Contrast.ratio(text, on: panel) < 4.5 {
            let toWhite = AccentColour.nudge(text, lighter: true) { Contrast.ratio($0, on: panel) >= 4.5 }
            let toBlack = AccentColour.nudge(text, lighter: false) { Contrast.ratio($0, on: panel) >= 4.5 }
            text = Contrast.ratio(dark ? toWhite : toBlack, on: panel) >= 4.5 ? (dark ? toWhite : toBlack) : (dark ? toBlack : toWhite)
        }
        // The background, where there is no flood, holds the same words as the panels: if they wouldn't read on it (dark
        // panels picked over a light ground, say), it is moved in lightness, away from the words, until they do.
        var ground = RGBA(self.ground.base).over(white)
        var groundMoved = false
        if flood == nil {
            let asked = pickedGround ?? ground
            ground = AccentColour.nudge(asked, lighter: text.luminance < 0.18) { Contrast.ratio(text, on: $0) >= 4.5 }
            groundMoved = pickedGround != nil || ground != asked
        }
        let under = flood == nil ? [panel, ground] : [panel]
        func readable(_ colour: Color, floor: Double) -> Color {
            let solid = RGBA(colour).over(panel)
            return AccentColour.nudge(solid, lighter: dark) { worst($0, on: under) >= floor }.color
        }
        /// A quiet colour keeps how strong it was and takes the new text's hue; a solid one becomes a share of the text.
        func quiet(_ colour: Color, _ share: Double) -> Color {
            let alpha = RGBA(colour).a
            return text.color.opacity(alpha > 0.001 && alpha < 0.999 ? alpha : share)
        }

        ink.isDark = dark
        ink.primary = text.color
        let notes = [increaseContrast ? 0.9 : 0.76, 0.86, 1].first { worst(RGBA(text.r, text.g, text.b, $0), on: under) >= 4.5 } ?? 1
        ink.secondary = text.color.opacity(notes)
        ink.rim = quiet(rim, 0.2)
        ink.wash = quiet(wash, 0.08)
        ink.rule = quiet(rule, increaseContrast ? 0.5 : 0.16)
        ink.buttonFill = quiet(buttonFill, 0.1)
        ink.hover = quiet(hover, 0.06)
        ink.selection = quiet(selection, 0.12)
        if RGBA(sheet.edge).a > 0.001 { ink.sheet.edge = quiet(sheet.edge, 1) }
        ink.red = readable(red, floor: 4.5)
        ink.amber = readable(amber, floor: 4.5)
        ink.green = readable(green, floor: 4.5)
        ink.dots = dots.map { readable($0, floor: 3) }

        if pickedPanel != nil {
            ink.paper = panel.color
            ink.surface = panel.color
            ink.raised = Self.mix(panel, text, dark ? 0.08 : 0).color
            ink.card = Self.mix(panel, text, 0.06).color
            // Custom panel colours must render as solid panels; leaving a glass theme's translucent sheet over
            // the original ground makes dark custom panels show white text over light frosted glass (~1.1:1).
            ink.sheet.glass = nil
        } else if dark != self.isDark {
            ink.sheet.glass = nil
        }
        if let pickedGround {
            if var flood = flood {
                // The flood in the picked colour, its words whichever of paper and near-black reads on it, its boxes a deeper
                // (or, on a pale flood, a lighter) pass of it, and its marks moved until they show.
                let block = pickedGround
                let cream = RGBA(0.984, 0.973, 0.945), deep = RGBA(0.09, 0.07, 0.1)
                let words = Contrast.ratio(cream, on: block) >= Contrast.ratio(deep, on: block) ? cream : deep
                let lightWords = words == cream
                func onFlood(_ colour: Color, floor: Double) -> Color {
                    AccentColour.nudge(RGBA(colour).over(block), lighter: lightWords) { Contrast.ratio($0, on: block) >= floor }.color
                }
                flood.block = block.color
                flood.deep = Self.mix(block, lightWords ? RGBA(0, 0, 0) : white, 0.22).color
                flood.words = words.color
                flood.rule = words.color.opacity(increaseContrast ? 0.6 : 0.3)
                flood.mark = onFlood(flood.mark, floor: 3)
                flood.accentWords = onFlood(flood.accentWords, floor: 4.5)
                flood.red = onFlood(flood.red, floor: 4.5)
                flood.amber = onFlood(flood.amber, floor: 4.5)
                flood.green = onFlood(flood.green, floor: 4.5)
                flood.dots = flood.dots.map { onFlood($0, floor: 3) }
                ink.style.flood = flood
            }
        }
        if flood == nil, groundMoved {
            ink.sidebar = ground.color
            ink.ground = .flat(ground.color)
        }
        return ink
    }

    /// `share` of the way from one opaque colour to another.
    private static func mix(_ a: Contrast.RGBA, _ b: Contrast.RGBA, _ share: Double) -> Contrast.RGBA {
        Contrast.RGBA(a.r + (b.r - a.r) * share, a.g + (b.g - a.g) * share, a.b + (b.b - a.b) * share)
    }
}
