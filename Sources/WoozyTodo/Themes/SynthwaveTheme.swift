// Synthwave: an always-dark neon sunset. A magenta banner across the top with sun rays turning behind it and the day's progress as its glowing horizon, the prompt right under it, translucent neon bands down the list, a scrolling floor grid at the foot, Futura chrome, cyan neon diamonds and a timer-first pill.
import SwiftUI

extension Theme {
    static let synthwave: Theme = {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        let pink = rgb(255, 61, 154)
        let cyan = rgb(53, 230, 255)
        let violet = rgb(150, 90, 255)

        var t = Theme(
            id: "synthwave",
            name: "Synthwave",
            appearance: .alwaysDark,
            palette: ThemePalette(light: synthwaveInk(increaseContrast: false),
                                  dark: synthwaveInk(increaseContrast: false),
                                  lightContrast: synthwaveInk(increaseContrast: true),
                                  darkContrast: synthwaveInk(increaseContrast: true)),
            // Futura is the chrome heading ("TODAY" in wide capitals on the banner). Everything read as words is Avenir Next.
            type: ThemeType(heading: .named("Futura", fallback: .system),
                            content: .named("Avenir Next", fallback: .system),
                            chrome: .named("Avenir Next", fallback: .system),
                            sizes: .init(title: 24, body: 16, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 3),
                            bodyLineStep: 22, firstLineHeight: 21,
                            weights: .init(regular: .regular, medium: .medium, semibold: .semibold, bold: .bold),
                            labelCase: .uppercase, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 16, pillRadius: nil, rowRadius: 0, cardRadius: 8,
                              buttonRadius: 6, compactButtonRadius: 5, actionButtonRadius: 7, fieldRadius: 8,
                              dragChipRadius: 6, flightRadius: 4,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 0.75,
                              tickStroke: 2, tickStrokeStrong: 2.5, cardEdge: 1.25, dropEdge: 1.5, focusRing: 2, ringStroke: 2.5,
                              // Numbered headers read as a cassette's track list ("01 TODAY", "02 WHENEVER"), digits in cyan neon.
                              tick: .diamond, groupHeader: .numbered,
                              pillBarWidth: 30, pillBarHeight: 4, doneGlyph: .check),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 30, y: 14, alpha: 0.55), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.25)),
                                  panel: .init(wide: ShadowLayer(radius: 24, y: 12, alpha: 0.45), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.2)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 14, y: 8, alpha: 0.45), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.2)),
                                  pill: .init(wide: ShadowLayer(radius: 8, y: 4, alpha: 0.35), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.15)),
                                  dragChip: ShadowLayer(radius: 10, y: 4, alpha: 0.5),
                                  dragChipDark: ShadowLayer(radius: 10, y: 4, alpha: 0.5)),
            dress: ThemeDress(dateLabel: .plainText, projectMarker: .dot, workingCard: .outlined,
                              subtaskConnector: .guideLine, pillProgress: .underline),
            motion: .snappy,
            glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: ">"))

        t.type.tracking = .init(heading: 4, content: 0, chrome: 0.5)
        t.type.casesButtons = true
        t.type.ellipsis = "..."
        t.layout = ThemeLayout(rowHeight: 36, cardHeight: 52, tickSize: 16, groupHeaderHeight: 30, gutter: 20, groupGap: 12, blockGap: 10)
        t.surface.edge = .gradientRim(width: 1.25, colors: [.same(pink.opacity(0.9)), .same(violet.opacity(0.55)), .same(cyan.opacity(0.85))])

        // The skeleton: a sunset banner edge to edge with the day's progress as its horizon, the prompt line right under it, every other
        // row on a translucent neon band, and a pill that leads with the running clock.
        t.structure = ThemeStructure(header: .banner(BannerHeader(fill: .same(rgb(196, 22, 136).opacity(0.74)), text: .same(rgb(255, 246, 252)))),
                                     rows: .striped(StripedRows(fill: .same(rgb(255, 70, 190).opacity(0.10)))),
                                     groups: .inline, captureAt: .top, captureForm: .promptLine,
                                     dateLine: .trailing, tickSide: .leading, pill: .timerFirst)

        let night = rgb(12, 6, 28)
        let floorGrid = rgb(214, 70, 210)
        t.scenery = ThemeScenery(
            panel: [
                // Night, deepening from a violet dusk under the banner to the floor.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(rgb(40, 10, 66)), 0), SceneryStop(.same(night), 0.35),
                                                     SceneryStop(.same(night), 0.75), SceneryStop(.same(rgb(26, 8, 48)), 1)], angle: 90)),
                // The banner band. Both layers stay in the top 80 pt, all under the banner (82 pt at Small text, more otherwise), so no list
                // word ever sits on them; the banner's own words sit on its 74% fill over them, at least 5:1 at the brightest ray.
                // Behind the banner: magenta at the leading end turning violet at the trailing end, so the banner's tint runs the same way.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(rgb(120, 12, 84)), 0), SceneryStop(.same(rgb(70, 18, 120)), 0.6),
                                                     SceneryStop(.same(rgb(40, 24, 130)), 1)], angle: 0),
                             region: .topBand(80), clearOfWords: true),
                // Sun rays turning behind the heading, rising from the banner's horizon.
                SceneryLayer(.sunburst(.init(color: .same(rgb(255, 80, 176)), rays: 10, center: UnitPoint(x: 0.72, y: 1.4), spread: 0.45, speed: 12,
                                             reach: 0.85, intensity: 1.8)),
                             region: .topBand(80), clearOfWords: true),
                // Small stars over the list, dim enough to sit beside words, going out and flaring back.
                SceneryLayer(.starfield(.init(count: 60, seed: 7, colors: [.same(.white), .same(cyan)], minSize: 0.7, maxSize: 2.1,
                                              twinkle: 0.85, twinkleSpeed: 0.7, brightness: 0.35, twinkleDepth: 1, twinkleFlare: 0.8))),
                // The sun under the floor, breathing a magenta glow up the foot of the list.
                SceneryLayer(.pulse(.init(style: .glow, color: .same(pink), center: UnitPoint(x: 0.5, y: 1), radius: 0.45, period: 2.5,
                                          low: 0.06, high: 0.3)),
                             region: .bottomBand(110)),
                // The floor grid at the foot, scrolling toward you.
                SceneryLayer(.horizon(.init(sunTop: .same(.clear), sunBottom: .same(.clear), horizonY: 0.18, sunRadius: 0, sunX: 0.5,
                                            sunBands: 0, gridColor: .same(floorGrid), lineWidth: 1, rays: 22, rows: 5,
                                            scroll: 1, glow: 0.9)),
                             opacity: 0.8, region: .bottomBand(46)),
                // A gloss sweeping across the whole panel every few seconds.
                SceneryLayer(.sheen(.init(color: .same(rgb(255, 120, 220)), period: 3, sweep: 2.4, width: 0.42, angle: 14, intensity: 1.25,
                                          delay: 0.75))),
                // A thinner cyan laser crossing the other way on its own beat, so some light is always moving over the list.
                SceneryLayer(.sheen(.init(color: .same(cyan), period: 3.7, sweep: 2.2, width: 0.22, angle: -18, intensity: 1.1, delay: 0))),
            ],
            pill: [
                // Night over the words, a magenta dusk glowing up from below the underline.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(rgb(9, 5, 24)), 0), SceneryStop(.same(rgb(24, 8, 48)), 0.55),
                                                     SceneryStop(.same(rgb(70, 14, 88)), 1)], angle: 90)),
                // Neon rays turning slowly behind it, the banner's sun in miniature.
                SceneryLayer(.sunburst(.init(color: .same(rgb(255, 110, 190)), rays: 18, center: UnitPoint(x: 0.85, y: 1.6), spread: 0.4, speed: 9,
                                             reach: 0.9, intensity: 0.7)),
                             opacity: 0.6),
                SceneryLayer(.sheen(.init(color: .same(rgb(255, 120, 220)), period: 4.5, sweep: 1.1, width: 0.35, angle: 20, intensity: 1, delay: 2))),
            ],
            scrim: nil,
            // The upper extreme is the brightest moment over words: both sheens crossing the foot's glow and grid, averaged over 8 pt
            // squares as the test averages them (measured every 0.1 s over 4 s: luminance 0.105 at the foot, 0.068 mid-list on a band).
            extremes: [.same(rgb(9, 5, 24)), .same(rgb(136, 60, 148))])
        t.effects = ThemeEffects(glow: GlowStyle(radius: 5, opacity: 0.95, accents: true, heading: true, panelEdge: true, pillEdge: true,
                                                 edgeColor: .same(pink)),
                                 // A neon tube round the finished title stutters and dies, then a pink ring races out across its group.
                                 completion: CompletionEffect(kind: .neonFlicker, colors: [.same(pink)], duration: 0.7, reach: 80, clip: .group,
                                                              then: .init(kind: .shockwave, delay: 0.3, duration: 0.8, colors: [.same(cyan), .same(violet)],
                                                                          origin: .tick),
                                                              intensity: 1),
                                 motion: ThemeMotionStyle(.glitch, hover: .sweep, count: .flip),
                                 arrival: .wipe(degrees: 90),
                                 pill: PillLife(beat: 0.8))
        return t
    }()

    /// Night-sky violet ground, near-white words, an ice-lavender secondary (so the diamonds' rims read cool), one cyan accent. Pink lives
    /// in the scenery, the rim and the banner.
    private static func synthwaveInk(increaseContrast ic: Bool) -> Ink {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        let cyan = rgb(53, 230, 255)
        let pink = rgb(255, 61, 154)
        let primary = ic ? Color.white : rgb(255, 246, 252)
        let secondary = ic ? rgb(220, 240, 255) : rgb(196, 226, 250)
        // Neon tubes only: cyan, violet, periwinkle, orchid. Never green, amber, red or pink.
        let projectDots = [cyan, rgb(168, 118, 255), rgb(118, 150, 255), rgb(206, 132, 255)]
        return Ink(isDark: true, increaseContrast: ic,
                   primary: primary,
                   secondary: secondary,
                   accent: cyan,
                   amber: rgb(255, 200, 92),
                   red: rgb(255, 135, 135),
                   green: rgb(118, 238, 140),
                   surface: rgb(14, 7, 32),
                   rim: pink.opacity(ic ? 0.95 : 0.5),
                   wash: rgb(28, 16, 58).opacity(0.95),
                   cursorFill: pink.opacity(0.18),
                   rule: rgb(255, 120, 210).opacity(ic ? 0.8 : 0.32),
                   buttonFill: ic ? rgb(70, 48, 112) : rgb(48, 28, 84),
                   onAccent: rgb(14, 7, 32),
                   dropFill: cyan.opacity(0.18),
                   attentionFill: pink.opacity(0.12),
                   ringTrack: cyan.opacity(ic ? 0.8 : 0.55),
                   shadow: .black,
                   projectDots: projectDots)
    }
}
