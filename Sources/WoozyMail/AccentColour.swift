// A custom accent colour on any theme: the hex it is kept as, and the pure derivation that turns one picked colour into a readable fill, the ink on it, the accent for words and the toast's doing-word, for each theme, appearance and Increase Contrast.
import SwiftUI

enum AccentColour {
    /// What one picked colour becomes in one ink.
    struct Derived: Equatable {
        /// Filled controls, marks, focus, tints: at least 3:1 (4.5:1 under Increase Contrast) on every surface.
        var fill: Contrast.RGBA
        /// Words and glyphs on the fill: black or white, at least 4.5:1 on it.
        var onFill: Contrast.RGBA
        /// Accent words (text buttons, links): at least 4.5:1 (7:1 under Increase Contrast) on every surface.
        var text: Contrast.RGBA
        /// The toast's doing-word, on the theme's own toast fill when it has one.
        var toastAction: Contrast.RGBA?
    }

    /// The floors a derived accent meets.
    static func floors(increaseContrast: Bool) -> (fill: Double, text: Double) { increaseContrast ? (4.5, 7) : (3, 4.5) }

    // MARK: Hex

    /// "#RRGGBB" (the # optional) as a colour; nil for anything else.
    static func parse(_ hex: String?) -> Contrast.RGBA? {
        guard var text = hex?.trimmingCharacters(in: .whitespaces) else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return Contrast.RGBA(Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// The colour as "#RRGGBB", alpha dropped.
    static func hex(_ colour: Contrast.RGBA) -> String {
        func byte(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(colour.r), byte(colour.g), byte(colour.b))
    }

    // MARK: Derivation

    /// Every opaque surface an accent sits on in this ink: paper, raised cards, an in-flow card on paper and on the ground, the
    /// ground's base and each wash stop, and glass over each of those.
    static func surfaces(_ ink: MailInk) -> [Contrast.RGBA] {
        let paper = Contrast.RGBA(ink.paper).over(.init(1, 1, 1))
        var grounds = [Contrast.RGBA(ink.ground.base).over(.init(1, 1, 1))]
        if case .wash(let base, let stops) = ink.ground {
            let solidBase = Contrast.RGBA(base).over(.init(1, 1, 1))
            grounds += stops.map { Contrast.RGBA($0.color).over(solidBase) }
        }
        var all = [paper, Contrast.RGBA(ink.raised).over(paper), Contrast.RGBA(ink.card).over(paper)] + grounds
            + grounds.map { Contrast.RGBA(ink.card).over($0) }
        if let glass = ink.sheet.glass { all += grounds.map { Contrast.RGBA(glass).over($0) } }
        return all
    }

    /// The pure derivation. `dark` says which way to move: lighter on dark surfaces, darker on light ones. Only lightness moves
    /// (hue and saturation are kept), and only as far as the floors need.
    static func derive(_ picked: Contrast.RGBA, surfaces: [Contrast.RGBA], dark: Bool, increaseContrast: Bool,
                       toastFill: Contrast.RGBA? = nil) -> Derived {
        let floors = floors(increaseContrast: increaseContrast)
        let solid = Contrast.RGBA(picked.r, picked.g, picked.b)
        func clears(_ colour: Contrast.RGBA, _ floor: Double) -> Bool {
            surfaces.allSatisfy { Contrast.ratio(colour, on: $0) >= floor }
        }
        func bestInk(on fill: Contrast.RGBA) -> (Contrast.RGBA, Double) {
            let white = Contrast.RGBA(1, 1, 1), black = Contrast.RGBA(0, 0, 0)
            let (w, b) = (Contrast.ratio(white, on: fill), Contrast.ratio(black, on: fill))
            // Prefer white whenever it clears WCAG AA (4.5:1) so crimson/red/royal accents get crisp white labels instead of black.
            if w >= 4.5 { return (white, w) }
            return w >= b ? (white, w) : (black, b)
        }
        // The fill: as far as needed for the floor on every surface, then on, if neither black nor white reads on it yet.
        let fill = nudge(solid, lighter: dark) { clears($0, floors.fill) && bestInk(on: $0).1 >= 4.5 }
        let text = nudge(solid, lighter: dark) { clears($0, floors.text) }
        // Toward white on a dark toast, toward black on a light one.
        let toast = toastFill.map { ground in
            nudge(solid, lighter: ground.luminance < 0.18) { Contrast.ratio($0, on: ground) >= floors.text }
        }
        return Derived(fill: fill, onFill: bestInk(on: fill).0, text: text, toastAction: toast)
    }

    /// The first colour from `colour` toward white (or black) in lightness that passes; white (or black) if none does first.
    static func nudge(_ colour: Contrast.RGBA, lighter: Bool, until passes: (Contrast.RGBA) -> Bool) -> Contrast.RGBA {
        if passes(colour) { return colour }
        let (h, s, l) = hsl(colour)
        var step = 1
        while step <= 200 {
            let target = lighter ? l + (1 - l) * Double(step) / 200 : l * (1 - Double(step) / 200)
            let moved = rgb(h, s, target)
            if passes(moved) { return moved }
            step += 1
        }
        return lighter ? Contrast.RGBA(1, 1, 1) : Contrast.RGBA(0, 0, 0)
    }

    static func hsl(_ c: Contrast.RGBA) -> (h: Double, s: Double, l: Double) {
        let maxV = max(c.r, c.g, c.b), minV = min(c.r, c.g, c.b)
        let l = (maxV + minV) / 2
        guard maxV != minV else { return (0, 0, l) }
        let d = maxV - minV
        let s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
        var h: Double
        switch maxV {
        case c.r: h = (c.g - c.b) / d + (c.g < c.b ? 6 : 0)
        case c.g: h = (c.b - c.r) / d + 2
        default: h = (c.r - c.g) / d + 4
        }
        h /= 6
        return (h, s, l)
    }

    static func rgb(_ h: Double, _ s: Double, _ l: Double) -> Contrast.RGBA {
        guard s > 0 else { return Contrast.RGBA(l, l, l) }
        func channel(_ p: Double, _ q: Double, _ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        return Contrast.RGBA(channel(p, q, h + 1 / 3), channel(p, q, h), channel(p, q, h - 1 / 3))
    }
}

extension Contrast.RGBA {
    var color: Color { Color(red: r, green: g, blue: b).opacity(a) }
}

extension MailInk {
    /// This ink with a picked accent in place of the theme's, derived so it stays readable here. Red, amber and green stay.
    func withAccent(_ picked: Contrast.RGBA) -> MailInk {
        let derived = AccentColour.derive(picked, surfaces: AccentColour.surfaces(self), dark: isDark, increaseContrast: increaseContrast,
                                          toastFill: toast.map { Contrast.RGBA($0.fill) })
        var ink = self
        ink.accent = derived.fill.color
        ink.onAccent = derived.onFill.color
        ink.accentText = derived.text.color
        if let action = derived.toastAction { ink.toast?.action = action.color }
        return ink
    }
}
