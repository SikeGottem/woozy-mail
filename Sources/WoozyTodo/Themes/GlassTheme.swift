// Glass, the default theme: Apple's liquid glass for the panel and pill, with a tint behind the words that keeps them readable over any wallpaper; otherwise Classic.
import SwiftUI

extension Theme {
    static let glass = Theme(
        id: "glass",
        name: "Glass",
        appearance: .matchSystem,
        palette: ThemePalette(light: glassInk(dark: false),
                              dark: glassInk(dark: true),
                              // Increase Contrast draws the opaque surface, so it takes Classic's firmed-up colours as they are.
                              lightContrast: Theme.classic.palette.lightContrast,
                              darkContrast: Theme.classic.palette.darkContrast),
        type: Theme.classic.type,
        shape: {
            var shape = Theme.classic.shape
            // A touch rounder, as the system's glass panels are.
            shape.panelRadius = 26
            return shape
        }(),
        surface: {
            var surface = Theme.classic.surface
            surface.kind = .liquidGlass
            // The least tint that still keeps primary and secondary text at 4.5:1 or better with pure black (light) or pure white
            // (dark) behind the glass. Measured by `Theme.worstContrast`, and pinned by a test.
            surface.glass = GlassStyle(tintLight: 0.7, tintDark: 0.75)
            return surface
        }(),
        dress: Theme.classic.dress,
        motion: .standard,
        glyphs: Theme.classic.glyphs)

    /// Classic's colours with the surface as the glass's tint, and the accent a step deeper so it holds up on the lightest tint.
    private static func glassInk(dark: Bool) -> Ink {
        var ink = dark ? Theme.classic.palette.dark : Theme.classic.palette.light
        if dark {
            ink.surface = Color(red: 22 / 255, green: 22 / 255, blue: 26 / 255)
            ink.secondary = Color.white.opacity(0.75)
            ink.ringTrack = ink.secondary.opacity(0.28)
            ink.rim = .white.opacity(0.14)
        } else {
            ink.surface = .white
            ink.accent = Color(red: 0, green: 72 / 255, blue: 180 / 255)
            ink.cursorFill = ink.accent.opacity(0.12)
            ink.dropFill = ink.accent.opacity(0.14)
            ink.rim = .black.opacity(0.08)
        }
        return ink
    }
}
