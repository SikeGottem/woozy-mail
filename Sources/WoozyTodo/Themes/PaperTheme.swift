// Paper: a ledger page in cream stock and fountain-pen ink. Georgia throughout, a hero count of what's left, every row a ruled cell with a tick column, double-ruled group headers, italic dates, a bare prompt line at the foot, a tabbed pill; lamplight breathes over a grained page, a done row is struck through in ink and stamped PAID.
import SwiftUI

extension Theme {
    static let paper: Theme = {
        var t = Theme(
            id: "paper",
            name: "Paper",
            appearance: .matchSystem,
            palette: ThemePalette(light: paperInk(dark: false, increaseContrast: false),
                                  dark: paperInk(dark: true, increaseContrast: false),
                                  lightContrast: paperInk(dark: false, increaseContrast: true),
                                  darkContrast: paperInk(dark: true, increaseContrast: true)),
            type: ThemeType(heading: .named("Georgia", fallback: .serif),
                            content: .named("Georgia", fallback: .serif),
                            chrome: .named("Georgia", fallback: .serif),
                            sizes: .init(title: 22, body: 16, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 2),
                            bodyLineStep: 22, firstLineHeight: 21,
                            // Georgia has two weights worth using: regular and bold. Medium stays regular, as printed text would.
                            weights: .init(regular: .regular, medium: .regular, semibold: .bold, bold: .bold),
                            labelCase: .lowercase, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 4, pillRadius: 6, rowRadius: 0, cardRadius: 0,
                              buttonRadius: 2, compactButtonRadius: 2, actionButtonRadius: 3, fieldRadius: 3,
                              dragChipRadius: 2, flightRadius: 2,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 1,
                              tickStroke: 1.25, tickStrokeStrong: 1.75, cardEdge: 1, dropEdge: 1.5, focusRing: 1.5, ringStroke: 2,
                              tick: .square, groupHeader: .doubleRule),
            surface: SurfaceStyle(kind: .flat,
                                  // Flat draws no shadow; these are only what a dragged row casts.
                                  keyPanel: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  panel: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  pill: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  dragChip: ShadowLayer(radius: 3, y: 1, alpha: 0.12),
                                  dragChipDark: ShadowLayer(radius: 3, y: 1, alpha: 0.4)),
            dress: ThemeDress(dateLabel: .italicText, projectMarker: .leadingBar, workingCard: .largeTimer,
                              subtaskConnector: .indentOnly, pillProgress: .ring),
            motion: .calm,
            glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: "+"))

        // The ledger's own book-keeping border: a second ruled line just inside the page's edge.
        t.surface.edge = .doubleOutline(gap: 3, width: 0.75, color: .ink(\.rule))
        t.layout = ThemeLayout(rowHeight: 34, cardHeight: 50, tickSize: 15, groupHeaderHeight: 32, gutter: 12, groupGap: 8, blockGap: 10)

        // The skeleton: a big Georgia figure of what's left, a ruled table of cells with a tick column, ruled headers, the date at
        // each line's end in italic, a bare prompt line at the foot of the page, and a tab on the pill holding the day's progress.
        t.structure = ThemeStructure(header: .hero(HeroHeader(figure: .remaining, size: 62)),
                                     rows: .boxed(BoxedRows(color: .ink(\.rule), columnRule: true)),
                                     groups: .inline,
                                     captureAt: .bottom, captureForm: .promptLine,
                                     dateLine: .trailing, tickSide: .leading,
                                     pill: .tab(PillTab(fill: .fixed(light: Color(red: 0.86, green: 0.79, blue: 0.64), dark: Color(red: 0.30, green: 0.26, blue: 0.20)))))

        // Lamplight on a desk: a still paper grain, and one deliberate moving thing, the desk lamp's warm pool breathing slowly in the
        // page's top corner. The page reads finished without any of it.
        let lamp = SceneryColor.fixed(light: Color(red: 0.86, green: 0.62, blue: 0.24), dark: Color(red: 0.70, green: 0.50, blue: 0.25))
        let fibre = SceneryColor.fixed(light: Color(red: 0.42, green: 0.32, blue: 0.16), dark: Color(red: 0.05, green: 0.03, blue: 0.01))
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.grain(.init(style: .speckle, density: 5, minSize: 0.5, maxSize: 1.2, colors: [fibre], seed: 11)),
                             opacity: 0.42, blend: .multiply),
                SceneryLayer(.grain(.init(style: .dust, density: 1.2, minSize: 1.5, maxSize: 3.2, colors: [fibre], seed: 23)),
                             opacity: 0.1, blend: .multiply),
                SceneryLayer(.pulse(.init(style: .glow, color: lamp, center: UnitPoint(x: 0.92, y: 0.0), radius: 0.6, period: 5,
                                          low: 0.04, high: 0.62, intensity: 1)),
                             opacity: 0.7, region: .topBand(280)),
            ],
            pill: [
                SceneryLayer(.grain(.init(style: .speckle, density: 6, minSize: 0.5, maxSize: 1.2, colors: [fibre], seed: 3)),
                             opacity: 0.5, blend: .multiply),
                SceneryLayer(.sheen(.init(color: lamp, period: 6, sweep: 1.6, width: 0.4, angle: 18, intensity: 1.2, delay: 1.5))),
            ],
            scrim: nil,
            // Declared for the lamp at the top of its breath (sampled under the gear and Close), not only the still at time 0.
            extremes: [.fixed(light: Color(red: 0.87, green: 0.75, blue: 0.55), dark: Color(red: 0.12, green: 0.10, blue: 0.08)),
                       .fixed(light: Color(red: 0.965, green: 0.937, blue: 0.863), dark: Color(red: 0.38, green: 0.29, blue: 0.17))])

        // Ticking a line off: a fine fountain-pen stroke drawn through the title, then a PAID stamp thumped at the line's end in the
        // done colour, tilted as a hand would, knocking a few ink specks loose. Both stay inside the row.
        let pen = SceneryColor.fixed(light: Color(red: 0.11, green: 0.16, blue: 0.40), dark: Color(red: 0.62, green: 0.74, blue: 1.0))
        t.effects = ThemeEffects(
            completion: CompletionEffect(kind: .handStrike, colors: [pen], duration: 0.7, scale: 1.3, clip: .row, direction: -6,
                                         then: .init(kind: .stamp, delay: 0.38, duration: 1.0, colors: [.ink(\.green)]),
                                         text: "PAID", intensity: 1),
            motion: ThemeMotionStyle(.calm, hover: .underline, count: .roll, stagger: 0.04),
            arrival: .wipe(degrees: 0),
            pill: PillLife(beat: 0.6))
        return t
    }()

    /// Cream stock with blue-black ink and a red pen; the dark page is a night-reading sheet in warm brown with cream ink.
    private static func paperInk(dark: Bool, increaseContrast ic: Bool) -> Ink {
        func c(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
        }
        let projectDots = Theme.classic.palette.roles(dark: dark, increaseContrast: false).projectDots
        if dark {
            let accent = c(0x8FB0FF)
            let amber = c(0xF0B460)
            let secondary = ic ? c(0xE6DDC8) : c(0xD3C9B3)
            return Ink(isDark: true, increaseContrast: ic,
                       primary: ic ? c(0xFFFBF0) : c(0xEFE6D0),
                       secondary: secondary,
                       accent: accent, amber: amber, red: c(0xFF8C7E), green: c(0x7BCB8C),
                       surface: c(0x1E1A15),
                       rim: c(0xEFE6D0).opacity(ic ? 0.6 : 0.42),
                       wash: c(0xEFE6D0).opacity(0.06),
                       cursorFill: accent.opacity(0.16),
                       rule: c(0xEFE6D0).opacity(ic ? 0.55 : 0.36),
                       buttonFill: c(0xEFE6D0).opacity(ic ? 0.20 : 0.10),
                       onAccent: c(0x1E1A15),
                       dropFill: accent.opacity(0.20),
                       attentionFill: amber.opacity(0.10),
                       ringTrack: secondary.opacity(0.30),
                       shadow: .black,
                       projectDots: projectDots)
        }
        let ink = c(0x1D2230)
        let accent = ic ? c(0x14224F) : c(0x1F2F66)
        let amber = ic ? c(0x663D00) : c(0x7F4D00)
        let secondary = ic ? c(0x3A352A) : c(0x504A3C)
        return Ink(isDark: false, increaseContrast: ic,
                   primary: ic ? c(0x0A0D16) : ink,
                   secondary: secondary,
                   accent: accent, amber: amber, red: ic ? c(0x9C1A14) : c(0xB3261E), green: ic ? c(0x1F5A30) : c(0x2A6A3C),
                   surface: c(0xF6EFDC),
                   rim: ink.opacity(ic ? 0.7 : 0.35),
                   wash: Color(red: 0.45, green: 0.35, blue: 0.15).opacity(0.08),
                   cursorFill: accent.opacity(0.10),
                   rule: ink.opacity(ic ? 0.55 : 0.28),
                   buttonFill: Color(red: 0.45, green: 0.35, blue: 0.15).opacity(ic ? 0.18 : 0.11),
                   onAccent: c(0xFFFBF0),
                   dropFill: accent.opacity(0.12),
                   attentionFill: amber.opacity(0.10),
                   ringTrack: secondary.opacity(0.28),
                   shadow: Color(red: 0.2, green: 0.15, blue: 0.05),
                   projectDots: projectDots)
    }
}
