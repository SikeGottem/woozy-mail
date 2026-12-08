// Nocturne: a night sky you can read, always dark. A huge Baskerville count of what's left hangs in the sky over Optima rows strung on a constellation line (ticks are its stars), dates in italics under each title, a bare star prompt at the foot; stars twinkle hard, meteors cross the heading, fog drifts, a shockwave and sparkle mark each done task, and it arrives through an iris.
import SwiftUI

extension Theme {
    static let nocturne: Theme = {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        let moonlight = rgb(246, 236, 206)     // the moon, done and live
        let gold = rgb(228, 194, 124)          // today, and the rim's warm corner
        let starlight = rgb(176, 196, 255)     // the constellation line and the accent
        let starWhite = rgb(236, 240, 255)
        let starBlue = rgb(190, 208, 255)
        let zenith = rgb(4, 6, 19)             // top of the sky, the darkest the scenery gets
        let midnight = rgb(10, 15, 38)         // the surface
        let horizon = rgb(22, 33, 68)          // the foot of the sky
        let fogBlue = rgb(70, 86, 150)

        var theme = Theme(
            id: "nocturne",
            name: "Nocturne",
            appearance: .alwaysDark,
            palette: ThemePalette(light: nocturneInk(increaseContrast: false),
                                  dark: nocturneInk(increaseContrast: false),
                                  lightContrast: nocturneInk(increaseContrast: true),
                                  darkContrast: nocturneInk(increaseContrast: true)),
            type: ThemeType(heading: .named("Baskerville", fallback: .serif),
                            content: .named("Optima", fallback: .system),
                            chrome: .named("Optima", fallback: .system),
                            sizes: .init(title: 27, body: 16, note: 14),
                            lineSpacing: .init(title: 2, body: 4, note: 2),
                            bodyLineStep: 22, firstLineHeight: 20,
                            // Nothing heavier than asked: titles stay in Optima's book weight, emphasis is Optima Bold only when bold.
                            weights: .init(regular: .regular, medium: .regular, semibold: .medium, bold: .semibold),
                            labelCase: .uppercase, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 24, pillRadius: nil, rowRadius: 10, cardRadius: 12,
                              buttonRadius: 8, compactButtonRadius: 7, actionButtonRadius: 10, fieldRadius: 14,
                              dragChipRadius: 10, flightRadius: 6,
                              hairline: 0.75, hairlineContrast: 1.25, ruleWidth: 0.5,
                              tickStroke: 1.1, tickStrokeStrong: 1.5, cardEdge: 0.75, dropEdge: 1.25, focusRing: 1.5, ringStroke: 2,
                              tick: .circle, groupHeader: .plainLabel,
                              pillBarWidth: 30, pillBarHeight: 4, doneGlyph: .star),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 36, y: 18, alpha: 0.5), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.25)),
                                  panel: .init(wide: ShadowLayer(radius: 28, y: 14, alpha: 0.42), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.22)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 16, y: 8, alpha: 0.42), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.2)),
                                  pill: .init(wide: ShadowLayer(radius: 10, y: 5, alpha: 0.34), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.18)),
                                  dragChip: ShadowLayer(radius: 12, y: 5, alpha: 0.5),
                                  dragChipDark: ShadowLayer(radius: 12, y: 5, alpha: 0.5)),
            dress: ThemeDress(dateLabel: .italicText, projectMarker: .dot, workingCard: .outlined,
                              subtaskConnector: .indentOnly, pillProgress: .underline),
            motion: .calm,
            glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: "\u{2726}"))

        theme.type.tracking = .init(heading: 0.6, content: 0.1, chrome: 1.1)
        theme.type.headingGradient = HeadingGradient(from: .same(rgb(252, 248, 236)), to: .same(rgb(206, 218, 255)))
        theme.type.ellipsis = "\u{2009}\u{2026}"

        // Roomy and unhurried: taller rows, a deeper card, more air between groups.
        theme.layout = ThemeLayout(rowHeight: 40, cardHeight: 56, tickSize: 17, groupHeaderHeight: 26, gutter: 22, groupGap: 16, blockGap: 8)

        // The skeleton: a hero count of what's left, a constellation line through the ticks, dates whispered under titles, a bare star prompt.
        theme.structure = ThemeStructure(header: .hero(HeroHeader(figure: .remaining, size: 66)),
                                         rows: .rail(RailRows(color: .same(starlight.opacity(0.62)), width: 1.5)),
                                         groups: .inline, captureAt: .bottom, captureForm: .promptLine,
                                         dateLine: .underTitle, tickSide: .leading, pill: .standard)

        // A thin moonlit rim, gold where the light falls at the top-leading corner, silver-blue round the rest.
        theme.surface.edge = .gradientRim(width: 1, colors: [.same(gold.opacity(0.5)), .same(starBlue.opacity(0.18)), .same(moonlight.opacity(0.06))])

        theme.scenery = ThemeScenery(
            panel: [
                // The sky: ink at the zenith, deepening to a lighter midnight blue at the foot, like the sky over a horizon.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(zenith), 0), SceneryStop(.same(midnight), 0.5),
                                                     SceneryStop(.same(horizon), 1)], angle: 90)),
                // A soft glow round the moon, faded to nothing well inside its band.
                SceneryLayer(.radialGradient(stops: [SceneryStop(.same(rgb(70, 86, 140)), 0),
                                                     SceneryStop(.same(rgb(70, 86, 140).opacity(0.4)), 0.45),
                                                     SceneryStop(.same(rgb(70, 86, 140).opacity(0)), 1)],
                                             center: UnitPoint(x: 0.7, y: 0.25), radius: 0.32),
                             opacity: 0.26, region: .topBand(240)),
                // The Milky Way: one faint diagonal river of light, so the night runs the panel's full height.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(starBlue.opacity(0)), 0), SceneryStop(.same(starBlue.opacity(0)), 0.34),
                                                     SceneryStop(.same(starBlue.opacity(0.05)), 0.46), SceneryStop(.same(starWhite.opacity(0.07)), 0.52),
                                                     SceneryStop(.same(starBlue.opacity(0.04)), 0.6), SceneryStop(.same(starBlue.opacity(0)), 0.74),
                                                     SceneryStop(.same(starBlue.opacity(0)), 1)], angle: 118)),
                // Dust: many tiny, faint, still stars, so the sky is never just a gradient.
                SceneryLayer(.starfield(.init(count: 90, seed: 44, colors: [.same(starWhite), .same(starBlue)],
                                              minSize: 0.4, maxSize: 0.8, twinkle: 0, twinkleSpeed: 0, brightness: 0.3))),
                // Everything below moves.
                // Fog blowing across the lower sky on a steady wind, under the list: you see it travel, words never notice it.
                SceneryLayer(.fog(.init(colors: [.same(fogBlue), .same(rgb(96, 84, 150))], bands: 3, puffs: 7, seed: 21, speed: 24,
                                        centerY: 0.62, spread: 0.72, thickness: 0.2, intensity: 1.3)),
                             opacity: 0.5, parallax: 4),
                // Stars across the list that go right out and flare back, each on its own beat: dim enough beside words, never still.
                SceneryLayer(.starfield(.init(count: 80, seed: 31, colors: [.same(starWhite), .same(starBlue)],
                                              minSize: 0.8, maxSize: 2.2, twinkle: 0.9, twinkleSpeed: 0.55, brightness: 0.42,
                                              twinkleDepth: 1, twinkleFlare: 0.8)), parallax: 6),
                // Meteors right across the sky, behind the list: long fading tails, faint enough to pass behind words.
                SceneryLayer(.shootingStars(.init(every: 2.4, seed: 17, color: .same(starWhite), length: 170, speed: 480, angle: 146, spread: 10,
                                                  width: 1.4, intensity: 0.55))),
                // Bright beacons in the margins, where no words ever sit (the gutters, outside the tick column and the counts),
                // with cross-flares that go out and come back.
                SceneryLayer(.starfield(.init(count: 8, seed: 12, colors: [.same(starWhite), .same(starBlue), .same(rgb(255, 238, 200))],
                                              minSize: 2.4, maxSize: 3.4, twinkle: 1, twinkleSpeed: 0.62, brightness: 1,
                                              twinkleDepth: 1, twinkleFlare: 0.9)),
                             region: SceneryRegion(x: 0.008, y: 0.22, width: 0.034, height: 0.7), clearOfWords: true),
                SceneryLayer(.starfield(.init(count: 8, seed: 13, colors: [.same(starWhite), .same(starBlue)],
                                              minSize: 2.4, maxSize: 3.4, twinkle: 1, twinkleSpeed: 0.68, brightness: 1,
                                              twinkleDepth: 1, twinkleFlare: 0.9)),
                             region: SceneryRegion(x: 0.958, y: 0.22, width: 0.034, height: 0.7), clearOfWords: true),
                // A few bright stars round the moon, between the hero figure and the buttons, flaring hard.
                SceneryLayer(.starfield(.init(count: 6, seed: 7, colors: [.same(starWhite), .same(starBlue), .same(rgb(255, 238, 200))],
                                              minSize: 2.2, maxSize: 3.2, twinkle: 1, twinkleSpeed: 0.75, brightness: 1,
                                              twinkleDepth: 0.95, twinkleFlare: 0.9)),
                             region: SceneryRegion(x: 0.44, y: 0, width: 0.32, height: 0, points: 84), clearOfWords: true, parallax: 10),
                // Bright meteors through the heading's sky, behind the moon, kept to the patch between the hero figure and the buttons.
                SceneryLayer(.shootingStars(.init(every: 1.9, seed: 11, color: .same(starWhite), length: 110, speed: 300, angle: 152, spread: 12,
                                                  width: 1.8, intensity: 1.3)),
                             region: SceneryRegion(x: 0.44, y: 0, width: 0.32, height: 0, points: 84), clearOfWords: true),
                // The crescent, over its stars and meteors: right of the hero figure, left of the header's buttons. No words ever sit there.
                SceneryLayer(.starfield(.init(count: 0, colors: [.same(starWhite)], twinkle: 0, twinkleSpeed: 0,
                                              moon: .init(center: UnitPoint(x: 0.6, y: 0.36), radius: 13, color: .same(moonlight), phase: 0.24, glow: 0.5))),
                             region: .topBand(96), clearOfWords: true, parallax: 10),
            ],
            pill: [
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(zenith), 0), SceneryStop(.same(midnight), 0.55),
                                                     SceneryStop(.same(rgb(18, 28, 60)), 1)], angle: 0)),
                // Moonlight rising at the pill's trailing end, as if the moon were just past it.
                SceneryLayer(.radialGradient(stops: [SceneryStop(.same(moonlight.opacity(0.24)), 0), SceneryStop(.same(moonlight.opacity(0.08)), 0.45),
                                                     SceneryStop(.same(moonlight.opacity(0)), 1)],
                                             center: UnitPoint(x: 1.0, y: 0.35), radius: 0.2)),
                // Dim stars through the pill going out and coming back; brighter ones, and a meteor skimming along the rim,
                // only in the thin strip of sky above the words.
                SceneryLayer(.starfield(.init(count: 16, seed: 23, colors: [.same(starWhite), .same(starBlue)],
                                              minSize: 0.7, maxSize: 1.5, twinkle: 0.9, twinkleSpeed: 0.6, brightness: 0.36,
                                              twinkleDepth: 1, twinkleFlare: 0.7))),
                SceneryLayer(.starfield(.init(count: 8, seed: 5, colors: [.same(starWhite), .same(starBlue), .same(rgb(255, 238, 200))],
                                              minSize: 1.2, maxSize: 2.2, twinkle: 1, twinkleSpeed: 0.7, brightness: 1,
                                              twinkleDepth: 1, twinkleFlare: 0.8)),
                             region: SceneryRegion(x: 0.08, y: 0.04, width: 0.84, height: 0.18)),
                SceneryLayer(.shootingStars(.init(every: 2.2, seed: 4, color: .same(starWhite), length: 80, speed: 240, angle: 177, spread: 2,
                                                  width: 1.3, intensity: 1.2)),
                             region: SceneryRegion(x: 0.04, y: 0.02, width: 0.92, height: 0.22)),
            ],
            scrim: SceneryScrim(.same(midnight), opacity: 0.2),
            extremes: [.same(zenith), .same(rgb(66, 76, 118))])

        theme.effects = ThemeEffects(
            glow: GlowStyle(radius: 7, opacity: 0.5, accents: true, heading: true, panelEdge: false, pillEdge: false),
            // A star going nova: a thin, faint ring of starlight racing out across the group, then a tight burst of moonlight
            // sparkles at the tick, small enough to stay in the row's gutter.
            completion: CompletionEffect(kind: .shockwave, colors: [.same(starlight), .same(starWhite)], duration: 0.7, scale: 0.8,
                                         clip: .group,
                                         then: .init(kind: .sparkle, delay: 0.22, duration: 0.7, colors: [.same(moonlight), .same(.white)], count: 16),
                                         intensity: 0.42),
            motion: ThemeMotionStyle(.floaty, hover: .glow),
            arrival: .iris,
            pill: PillLife(beat: 0.8))
        return theme
    }()

    /// Silver-blue words on midnight, starlight accent. The product's meanings keep their roles but take the night's colours: done and
    /// live are moonlight (the done disc, the working bar and timer, the pill's bar), today is gold, late a soft rose. No green.
    private static func nocturneInk(increaseContrast ic: Bool) -> Ink {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        let gold = rgb(228, 194, 124)
        let starlight = rgb(176, 196, 255)
        let silver = rgb(232, 236, 247)
        let secondary = ic ? rgb(216, 224, 242) : rgb(168, 182, 214)
        let moonlight = rgb(240, 232, 208)
        // Quiet: faint cool tones that sit back behind the dates.
        let projectDots = [rgb(150, 176, 240), rgb(176, 164, 232), rgb(140, 190, 212), rgb(160, 168, 228),
                           rgb(164, 176, 196), rgb(186, 178, 214), rgb(146, 184, 226), rgb(150, 156, 196)].map { $0.opacity(ic ? 1 : 0.55) }
        return Ink(isDark: true, increaseContrast: ic,
                   primary: ic ? .white : silver,
                   secondary: secondary,
                   accent: starlight,
                   amber: gold,
                   red: ic ? rgb(255, 178, 186) : rgb(230, 160, 170),
                   green: moonlight,
                   surface: rgb(15, 22, 50),
                   rim: silver.opacity(ic ? 0.55 : 0.12),
                   wash: starlight.opacity(ic ? 0.14 : 0.08),
                   cursorFill: starlight.opacity(ic ? 0.2 : 0.1),
                   rule: rgb(164, 178, 210).opacity(ic ? 0.6 : 0.2),
                   buttonFill: silver.opacity(ic ? 0.2 : 0.09),
                   onAccent: rgb(34, 44, 96),
                   dropFill: starlight.opacity(0.18),
                   attentionFill: gold.opacity(0.08),
                   ringTrack: secondary.opacity(0.28),
                   shadow: .black,
                   projectDots: projectDots)
    }
}
