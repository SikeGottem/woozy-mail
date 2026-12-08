// Classic: the panel's original look, value for value. An opaque near-white or near-black surface, system type, circle ticks, critically damped springs.
import SwiftUI

extension Theme {
    static let classic = Theme(
        id: "classic",
        name: "Classic",
        appearance: .matchSystem,
        palette: ThemePalette(light: classicInk(dark: false, increaseContrast: false),
                              dark: classicInk(dark: true, increaseContrast: false),
                              lightContrast: classicInk(dark: false, increaseContrast: true),
                              darkContrast: classicInk(dark: true, increaseContrast: true)),
        type: ThemeType(heading: .system, content: .system, chrome: .system,
                        sizes: .init(title: 22, body: 16, note: 14),
                        lineSpacing: .init(title: 2, body: 3, note: 2),
                        // 16 pt type at a line height of 22, and the height of one line's own words.
                        bodyLineStep: 22, firstLineHeight: 21,
                        labelCase: .asTyped, digits: .alignedOnly),
        shape: ThemeShape(panelRadius: 24, pillRadius: nil, rowRadius: 10, cardRadius: 12,
                          buttonRadius: 8, compactButtonRadius: 7, actionButtonRadius: 10, fieldRadius: 14,
                          dragChipRadius: 10, flightRadius: 5,
                          hairline: 0.5, hairlineContrast: 1, ruleWidth: 1,
                          tickStroke: 1.25, tickStrokeStrong: 1.5, cardEdge: 0.75, dropEdge: 1.5, focusRing: 2, ringStroke: 2.5,
                          tick: .circle, groupHeader: .labelRuleCount),
        surface: SurfaceStyle(kind: .opaque,
                              keyPanel: .init(wide: ShadowLayer(radius: 32, y: 16, alpha: 0.26), tight: ShadowLayer(radius: 3, y: 2, alpha: 0.08)),
                              panel: .init(wide: ShadowLayer(radius: 22, y: 18, alpha: 0.22), tight: ShadowLayer(radius: 3, y: 2, alpha: 0.08)),
                              liftedPill: .init(wide: ShadowLayer(radius: 14, y: 10, alpha: 0.24), tight: ShadowLayer(radius: 2, y: 2, alpha: 0.08)),
                              pill: .init(wide: ShadowLayer(radius: 7, y: 4, alpha: 0.18), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.06)),
                              dragChip: ShadowLayer(radius: 10, y: 4, alpha: 0.18),
                              dragChipDark: ShadowLayer(radius: 10, y: 4, alpha: 0.5)),
        dress: ThemeDress(dateLabel: .plainText, projectMarker: .dot, workingCard: .washWithEdge,
                          subtaskConnector: .guideLine, pillProgress: .ring),
        motion: .standard,
        glyphs: ThemeGlyphs(symbolScale: 1, capturePrompt: nil))

    /// The measured colours: body text clears 4.5:1 on the surface in both appearances, and Increase Contrast firms up every edge.
    private static func classicInk(dark: Bool, increaseContrast: Bool) -> Ink {
        let ic = increaseContrast
        let projectDots: [Color] = {
            // All cool or neutral: blue, violet, teal, indigo, slate, mauve, plum, sky. None is green, amber, orange, red or pink, so the
            // date column's red and amber only ever mean late and today, and green only progress.
            let values: [(Double, Double, Double)] = dark
                ? [(100, 170, 255), (180, 140, 255), (80, 205, 210), (140, 150, 255), (150, 165, 185), (180, 168, 200), (205, 130, 220), (130, 200, 240)]
                : [(0, 112, 224), (136, 80, 208), (0, 140, 150), (72, 84, 200), (90, 105, 125), (112, 100, 128), (160, 70, 180), (0, 130, 190)]
            return values.map { Color(red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255) }
        }()
        if dark {
            let accent = Color(red: 120 / 255, green: 180 / 255, blue: 1)
            let amber = Color(red: 1, green: 190 / 255, blue: 90 / 255)
            let secondary = Color.white.opacity(ic ? 0.85 : 0.72)
            return Ink(isDark: true, increaseContrast: ic,
                       primary: .white.opacity(ic ? 1 : 0.95),
                       secondary: secondary,
                       accent: accent,
                       amber: amber,
                       red: Color(red: 1, green: 130 / 255, blue: 120 / 255),
                       green: Color(red: 70 / 255, green: 215 / 255, blue: 120 / 255),
                       surface: Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255),
                       rim: .white.opacity(ic ? 0.3 : 0.10),
                       wash: .white.opacity(0.08),
                       cursorFill: accent.opacity(0.20),
                       rule: .white.opacity(ic ? 0.4 : 0.14),
                       buttonFill: .white.opacity(ic ? 0.24 : 0.14),
                       onAccent: .black,
                       dropFill: accent.opacity(0.22),
                       attentionFill: amber.opacity(0.10),
                       ringTrack: secondary.opacity(0.28),
                       shadow: .black,
                       projectDots: projectDots)
        }
        let accent = Color(red: 0, green: 88 / 255, blue: 208 / 255)
        let amber = Color(red: 156 / 255, green: 84 / 255, blue: 0)
        let secondary = Color.black.opacity(ic ? 0.85 : 0.72)
        // White on a near-white surface shows nothing, so in light mode the rim is a dark hairline, solid enough to see with Increase Contrast on.
        return Ink(isDark: false, increaseContrast: ic,
                   primary: .black.opacity(ic ? 1 : 0.92),
                   secondary: secondary,
                   accent: accent,
                   amber: amber,
                   red: Color(red: 190 / 255, green: 30 / 255, blue: 30 / 255),
                   green: Color(red: 20 / 255, green: 140 / 255, blue: 70 / 255),
                   surface: Color(red: 250 / 255, green: 250 / 255, blue: 252 / 255),
                   rim: .black.opacity(ic ? 0.42 : 0.10),
                   wash: .black.opacity(0.05),
                   cursorFill: accent.opacity(0.12),
                   rule: .black.opacity(ic ? 0.45 : 0.12),
                   buttonFill: .black.opacity(ic ? 0.14 : 0.08),
                   onAccent: .white,
                   dropFill: accent.opacity(0.14),
                   attentionFill: amber.opacity(0.10),
                   ringTrack: secondary.opacity(0.28),
                   shadow: .black,
                   projectDots: projectDots)
    }
}
