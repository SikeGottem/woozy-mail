// Claude: a warm ivory page with a clay accent, serif task titles over sans chrome, soft round shapes, tinted chips and a calm, unhurried motion.
import SwiftUI

extension Theme {
    static let claude = Theme(
        id: "claude",
        name: "Claude",
        appearance: .matchSystem,
        palette: ThemePalette(light: claudeInk(dark: false, increaseContrast: false),
                              dark: claudeInk(dark: true, increaseContrast: false),
                              lightContrast: claudeInk(dark: false, increaseContrast: true),
                              darkContrast: claudeInk(dark: true, increaseContrast: true)),
        type: ThemeType(heading: .serif,
                        content: .serif,
                        chrome: .system,
                        // New York reads small, so titles and body sit a point larger than Classic's with more air between lines.
                        sizes: .init(title: 24, body: 17, note: 14),
                        lineSpacing: .init(title: 3, body: 3, note: 2),
                        bodyLineStep: 23, firstLineHeight: 21,
                        // Serif at medium and semibold stays gentle: nothing is drawn heavier than it's asked.
                        weights: .init(regular: .regular, medium: .regular, semibold: .medium, bold: .semibold),
                        labelCase: .asTyped, digits: .alignedOnly),
        shape: ThemeShape(panelRadius: 30, pillRadius: nil, rowRadius: 14, cardRadius: 16,
                          buttonRadius: 10, compactButtonRadius: 9, actionButtonRadius: 12, fieldRadius: 18,
                          dragChipRadius: 14, flightRadius: 7,
                          hairline: 0.5, hairlineContrast: 1, ruleWidth: 1,
                          tickStroke: 1.5, tickStrokeStrong: 1.75, cardEdge: 0.75, dropEdge: 1.5, focusRing: 2, ringStroke: 3,
                          tick: .circle, groupHeader: .plainLabel),
        surface: SurfaceStyle(kind: .opaque,
                              // Soft, warm-tinted lift, wider and lower than Classic's.
                              keyPanel: .init(wide: ShadowLayer(radius: 40, y: 20, alpha: 0.20), tight: ShadowLayer(radius: 4, y: 2, alpha: 0.06)),
                              panel: .init(wide: ShadowLayer(radius: 28, y: 20, alpha: 0.16), tight: ShadowLayer(radius: 3, y: 2, alpha: 0.06)),
                              liftedPill: .init(wide: ShadowLayer(radius: 18, y: 12, alpha: 0.20), tight: ShadowLayer(radius: 2, y: 2, alpha: 0.06)),
                              pill: .init(wide: ShadowLayer(radius: 9, y: 5, alpha: 0.15), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.05)),
                              dragChip: ShadowLayer(radius: 12, y: 5, alpha: 0.16),
                              dragChipDark: ShadowLayer(radius: 12, y: 5, alpha: 0.45)),
        dress: ThemeDress(dateLabel: .tintedChip, projectMarker: .dot, workingCard: .solidFill,
                          subtaskConnector: .guideLine, pillProgress: .ring),
        motion: .calm,
        glyphs: ThemeGlyphs(symbolScale: 1, capturePrompt: nil))

    /// Warm ivory and clay in light, warm charcoal and a lighter clay in dark. Every text role clears 4.5:1 on its surface.
    private static func claudeInk(dark: Bool, increaseContrast ic: Bool) -> Ink {
        func c(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
        }
        let projectDots = Theme.classic.palette.roles(dark: dark, increaseContrast: false).projectDots
        if dark {
            let accent = c(0xE58E6A)
            let amber = c(0xF0B460)
            let secondary = ic ? c(0xE2DFD4) : c(0xC3C0B5)
            return Ink(isDark: true, increaseContrast: ic,
                       primary: ic ? c(0xFFFFFF) : c(0xF1EFE7),
                       secondary: secondary,
                       accent: accent, amber: amber, red: c(0xFF8D80), green: c(0x6FD090),
                       surface: c(0x262624),
                       rim: Color.white.opacity(ic ? 0.32 : 0.10),
                       wash: Color.white.opacity(0.06),
                       cursorFill: accent.opacity(0.18),
                       rule: Color.white.opacity(ic ? 0.4 : 0.12),
                       buttonFill: Color.white.opacity(ic ? 0.22 : 0.10),
                       onAccent: c(0x1F1E1D),
                       dropFill: accent.opacity(0.20),
                       attentionFill: amber.opacity(0.10),
                       ringTrack: secondary.opacity(0.28),
                       shadow: .black,
                       projectDots: projectDots)
        }
        let accent = ic ? c(0x8F3418) : c(0xA8472A)
        let amber = ic ? c(0x724500) : c(0x8A5300)
        let secondary = ic ? c(0x3F3D39) : c(0x5C5A55)
        return Ink(isDark: false, increaseContrast: ic,
                   primary: ic ? c(0x000000) : c(0x1F1E1D),
                   secondary: secondary,
                   accent: accent, amber: amber, red: ic ? c(0x9C1A14) : c(0xB3261E), green: ic ? c(0x1F6A3D) : c(0x2B7A4B),
                   surface: c(0xFAF9F5),
                   rim: Color(red: 0.12, green: 0.1, blue: 0.08).opacity(ic ? 0.45 : 0.12),
                   wash: Color(red: 0.4, green: 0.3, blue: 0.2).opacity(0.07),
                   cursorFill: accent.opacity(0.10),
                   rule: Color(red: 0.12, green: 0.1, blue: 0.08).opacity(ic ? 0.45 : 0.13),
                   buttonFill: Color(red: 0.4, green: 0.3, blue: 0.2).opacity(ic ? 0.18 : 0.10),
                   onAccent: .white,
                   dropFill: accent.opacity(0.13),
                   attentionFill: amber.opacity(0.10),
                   ringTrack: secondary.opacity(0.25),
                   shadow: Color(red: 0.25, green: 0.15, blue: 0.08),
                   projectDots: projectDots)
    }
}
