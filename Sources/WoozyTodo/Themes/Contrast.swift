// Pure WCAG contrast arithmetic (luminance, alpha compositing, contrast ratio) and the grounds a theme guarantees its words sit on.
import AppKit
import SwiftUI

/// A colour as plain sRGB numbers, 0 to 1.
struct RGBA: Equatable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1

    static let black = RGBA(r: 0, g: 0, b: 0)
    static let white = RGBA(r: 1, g: 1, b: 1)

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    /// A SwiftUI colour resolved to sRGB, keeping its opacity.
    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(r: Double(ns.redComponent), g: Double(ns.greenComponent), b: Double(ns.blueComponent), a: Double(ns.alphaComponent))
    }

    func opacity(_ alpha: Double) -> RGBA { RGBA(r: r, g: g, b: b, a: a * alpha) }
}

enum Contrast {
    /// WCAG 2 relative luminance of an opaque colour.
    static func luminance(_ color: RGBA) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    /// `top` laid over an opaque `bottom`: the opaque colour the eye sees.
    static func over(_ top: RGBA, _ bottom: RGBA) -> RGBA {
        let a = max(0, min(1, top.a))
        return RGBA(r: top.r * a + bottom.r * (1 - a), g: top.g * a + bottom.g * (1 - a), b: top.b * a + bottom.b * (1 - a))
    }

    /// The WCAG contrast ratio of two opaque colours, 1 to 21.
    static func ratio(_ first: RGBA, _ second: RGBA) -> Double {
        let l1 = luminance(first)
        let l2 = luminance(second)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// Text in `text` (which may be translucent) on an opaque ground.
    static func ratio(text: RGBA, on ground: RGBA) -> Double {
        ratio(over(text, ground), ground)
    }
}

extension Theme {
    /// The opaque colours words can end up on, at the extremes. An opaque surface is itself, laid over black and white in case its colour
    /// is translucent. Glass is its tint over pure black and pure white: the worst any wallpaper can do, ignoring the glass's own frosting,
    /// which only helps. With Increase Contrast glass falls back to its opaque surface.
    ///
    /// With scenery (step 4), the words also sit on whatever the scenery draws, under the scrim: so the grounds are the scrim laid over
    /// each colour the theme declares as its scenery's extremes (`scenery.extremes`), as well as over the plain surface. Increase Contrast
    /// and Reduce Transparency drop scenery, so then only the surface counts.
    ///
    /// With a structure that lays fills under words (step 5: cards, notes, stripes, group containers, the status bar), each fill laid over
    /// every one of those grounds is a ground too. Structure is drawn under Increase Contrast as well, so its fills always count.
    func guaranteedGrounds(dark: Bool, increaseContrast: Bool) -> [RGBA] {
        let ink = ink(dark: dark, increaseContrast: increaseContrast)
        let grounds = surfaceGrounds(ink, dark: dark, increaseContrast: increaseContrast)
        let stacks = structure.fillStacks(ink).map { $0.map(RGBA.init) }
        guard !stacks.isEmpty else { return grounds }
        return grounds + stacks.flatMap { stack in grounds.map { ground in stack.reduce(ground) { Contrast.over($1, $0) } } }
    }

    /// The surface's grounds and its scenery's, before any structure fill.
    func surfaceGrounds(_ ink: Ink, dark: Bool, increaseContrast: Bool) -> [RGBA] {
        let surface = RGBA(ink.surface)
        var grounds: [RGBA]
        if self.surface.kind == .liquidGlass && !increaseContrast {
            let tinted = surface.opacity(self.surface.glass.tint(dark: appearance.isDark(system: dark)))
            grounds = [Contrast.over(tinted, .black), Contrast.over(tinted, .white)]
        } else {
            grounds = [Contrast.over(surface, .black), Contrast.over(surface, .white)]
        }
        guard !scenery.isEmpty, !increaseContrast else { return grounds }
        let extremes = scenery.extremes.map { RGBA($0.resolve(ink)) }.flatMap { [Contrast.over($0, grounds[0]), Contrast.over($0, grounds[1])] }
        let under = grounds + extremes
        guard let scrim = scenery.scrim else { return under }
        let tint = RGBA(scrim.color.resolve(ink)).opacity(scrim.opacity)
        return under.map { Contrast.over(tint, $0) }
    }

    /// The banner's words on its block, worst case, or nil when the theme has no banner.
    func bannerContrast(dark: Bool, increaseContrast: Bool) -> Double? {
        let ink = ink(dark: dark, increaseContrast: increaseContrast)
        return structure.bannerContrast(ink, grounds: surfaceGrounds(ink, dark: dark, increaseContrast: increaseContrast))
    }

    /// The lowest contrast a colour role reaches on any guaranteed ground.
    func worstContrast(_ role: KeyPath<Ink, Color>, dark: Bool, increaseContrast: Bool) -> Double {
        let text = RGBA(ink(dark: dark, increaseContrast: increaseContrast)[keyPath: role])
        return guaranteedGrounds(dark: dark, increaseContrast: increaseContrast).map { Contrast.ratio(text: text, on: $0) }.min() ?? 1
    }
}
