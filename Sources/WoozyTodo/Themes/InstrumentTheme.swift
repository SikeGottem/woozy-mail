// Instrument: lab hardware. Always dark graphite, one orange accent, Menlo chrome with tabular digits; a status-bar readout for a heading, a prompt line at the top, striped rows, numbered group channels in a sidebar, an LED level meter along the foot, a breathing orange lamp, mechanical motion with odometer counts, and a timer-first pill with chase lights.
import SwiftUI

extension Theme {
    static let instrument: Theme = {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        let orange = rgb(255, 128, 32)
        let ember = rgb(150, 58, 8)
        let graphite = rgb(14, 14, 16)
        let hot = rgb(255, 236, 214)

        var t = Theme(
            id: "instrument",
            name: "Instrument",
            appearance: .alwaysDark,
            palette: ThemePalette(light: instrumentInk(increaseContrast: false),
                                  dark: instrumentInk(increaseContrast: false),
                                  lightContrast: instrumentInk(increaseContrast: true),
                                  darkContrast: instrumentInk(increaseContrast: true)),
            type: ThemeType(heading: .system, content: .system, chrome: .named("Menlo", fallback: .monospaced),
                            sizes: .init(title: 22, body: 16, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 2),
                            bodyLineStep: 22, firstLineHeight: 21,
                            weights: .init(regular: .regular, medium: .medium, semibold: .semibold, bold: .bold),
                            labelCase: .lowercase, digits: .tabularEverywhere),
            shape: ThemeShape(panelRadius: 12, pillRadius: 10, rowRadius: 3, cardRadius: 5,
                              buttonRadius: 4, compactButtonRadius: 3, actionButtonRadius: 4, fieldRadius: 5,
                              dragChipRadius: 4, flightRadius: 3,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 1,
                              tickStroke: 1.5, tickStrokeStrong: 2, cardEdge: 1, dropEdge: 1.5, focusRing: 2, ringStroke: 3,
                              tick: .roundedSquare, groupHeader: .numbered, pillBarWidth: 40, pillBarHeight: 8),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 28, y: 14, alpha: 0.6), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.4)),
                                  panel: .init(wide: ShadowLayer(radius: 20, y: 14, alpha: 0.5), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.4)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 12, y: 8, alpha: 0.5), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.4)),
                                  pill: .init(wide: ShadowLayer(radius: 6, y: 4, alpha: 0.45), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.3)),
                                  dragChip: ShadowLayer(radius: 8, y: 4, alpha: 0.5),
                                  dragChipDark: ShadowLayer(radius: 8, y: 4, alpha: 0.6)),
            dress: ThemeDress(dateLabel: .filledChip, projectMarker: .leadingBar, workingCard: .largeTimer,
                              subtaskConnector: .guideLine, pillProgress: .segmentedBar),
            motion: .snappy,
            glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: nil))

        // A bezel: light along the top-left edge, dark along the bottom-right, like a panel set into a rack.
        t.surface.edge = .innerBevel(depth: 2, light: .same(.white.opacity(0.14)), dark: .same(.black.opacity(0.7)))
        t.layout = ThemeLayout(rowHeight: 32, cardHeight: 50, tickSize: 16, groupHeaderHeight: 28, gutter: 12, groupGap: 8, blockGap: 12)
        // Readout type: Menlo set a touch tight, so the status bar holds one line and channel labels fit a narrow column.
        t.type.tracking = .init(heading: 0, content: 0, chrome: -0.5)

        // The skeleton: a status readout across the top, the prompt under it, every other row on a graphite band, each group a
        // numbered channel in the leading column.
        t.structure = ThemeStructure(header: .statusBar(StatusBarHeader(fill: .same(rgb(32, 31, 34)))),
                                     rows: .striped(StripedRows(fill: .same(.white.opacity(0.065)))),
                                     groups: .sidebar(SidebarGroups(width: 92, divider: true)),
                                     captureAt: .top, captureForm: .promptLine,
                                     dateLine: .underTitle, tickSide: .leading, pill: .timerFirst)

        // The level meter is a module set into the foot, right of centre: clear of the footer's words on the leading side and the
        // count on the trailing side, and well in from the rounded corners.
        func meter(_ points: CGFloat) -> SceneryRegion { SceneryRegion(x: 0.56, width: 0.29, points: points, fromBottom: true) }
        t.scenery = ThemeScenery(
            panel: [
                // A faint scope graticule.
                SceneryLayer(.grid(.init(spacing: 16, lineWidth: 0.5, color: .same(.white), majorEvery: 4, majorWidth: 0.75, majorColor: .same(.white))),
                             opacity: 0.035),
                // The lamp: an orange glow breathing in the bottom-trailing corner, every two and a half seconds.
                SceneryLayer(.pulse(.init(style: .glow, color: .same(orange), center: UnitPoint(x: 1, y: 1), radius: 0.45, period: 2.5,
                                          low: 0.05, high: 0.6, intensity: 1)),
                             opacity: 0.7, region: .bottomBand(170)),
                // The scope's sweep: a narrow, low trace crossing the panel every two and a half seconds, under the words.
                SceneryLayer(.sheen(.init(color: .same(orange), period: 2.4, sweep: 1.3, width: 0.12, angle: 0, intensity: 0.5, delay: 0.4))),
                // The level meter, 38 pt of LED columns. The upper blocks are dim ember (words beside may meet them); the same
                // columns' lower blocks light hot orange in the floor strip no words reach.
                SceneryLayer(.equalizer(.init(style: .bars, colors: [.same(rgb(124, 50, 10)), .same(rgb(88, 34, 8))], bars: 13, gap: 3,
                                              height: 0.95, speed: 2, segments: 12, intensity: 1)),
                             region: meter(38)),
                SceneryLayer(.equalizer(.init(style: .bars, colors: [.same(orange), .same(rgb(255, 170, 90))], bars: 13, gap: 3,
                                              height: 0.95, speed: 2, segments: 4, intensity: 1.4)),
                             region: meter(14), clearOfWords: true),
            ],
            pill: [
                // Chase lights: two long arcs with hot heads, about a lap every two seconds.
                SceneryLayer(.edgeChase(.init(colors: [.same(ember), .same(orange), .same(hot)], lights: 2, length: 0.24, speed: 0.5, width: 2,
                                              cornerRadius: 10, inset: 1, intensity: 1.6))),
            ],
            scrim: nil,
            extremes: [.same(graphite), .same(rgb(136, 60, 18))])

        t.effects = ThemeEffects(
            glow: GlowStyle(radius: 5, opacity: 0.6, accents: true, heading: false, panelEdge: false, pillEdge: false, edgeColor: .ink(\.accent)),
            // Kept to the ticked row: a hot ring sweeps out of the tick across the row's words, then the row's band holds an orange
            // charge that drains over about a second.
            completion: CompletionEffect(kind: .shockwave, colors: [.same(orange), .same(hot)], duration: 0.55, reach: 170, clip: .row,
                                         then: .init(kind: .flash, delay: 0.08, duration: 1.2, colors: [.same(orange)]), intensity: 1.2),
            motion: ThemeMotionStyle(.mechanical, count: .roll),
            arrival: .wipe(degrees: 90),
            pill: PillLife(beat: 1))
        return t
    }()

    /// Near-black with one orange accent. Late is a red-pink, today a yellow-amber, so neither collides with the accent.
    private static func instrumentInk(increaseContrast ic: Bool) -> Ink {
        let accent = Color(red: 1, green: 128 / 255, blue: 32 / 255)
        let amber = Color(red: 1, green: 214 / 255, blue: 90 / 255)
        let secondary = Color.white.opacity(ic ? 0.9 : 0.8)
        let dots: [(Double, Double, Double)] = [(110, 170, 255), (170, 140, 255), (90, 200, 210), (140, 150, 255),
                                                (150, 165, 185), (180, 170, 205), (200, 140, 225), (130, 200, 240)]
        return Ink(isDark: true, increaseContrast: ic,
                   primary: .white.opacity(ic ? 1 : 0.94),
                   secondary: secondary,
                   accent: accent,
                   amber: amber,
                   red: Color(red: 1, green: 118 / 255, blue: 118 / 255),
                   green: Color(red: 80 / 255, green: 220 / 255, blue: 130 / 255),
                   surface: Color(red: 14 / 255, green: 14 / 255, blue: 16 / 255),
                   rim: .white.opacity(ic ? 0.38 : 0.16),
                   wash: .white.opacity(0.06),
                   cursorFill: accent.opacity(0.2),
                   rule: .white.opacity(ic ? 0.45 : 0.16),
                   buttonFill: .white.opacity(ic ? 0.26 : 0.17),
                   onAccent: .black,
                   dropFill: accent.opacity(0.22),
                   attentionFill: accent.opacity(0.12),
                   ringTrack: Color.white.opacity(ic ? 0.35 : 0.2),
                   shadow: .black,
                   projectDots: dots.map { Color(red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255) })
    }
}
