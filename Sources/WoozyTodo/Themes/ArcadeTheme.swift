// Arcade: a loud cabinet: a magenta marquee banner with the day's progress, chunky outlined cards on hard offset shadows inside cyan-stripped groups, ticks at the end like buttons, Silom over a Menlo HUD, chevrons scrolling, lights chasing the edge, fireworks and a "+100" on every tick.
import SwiftUI

extension Theme {
    /// Light and dark are one cabinet: a navy ink (lilac-white body by day, deep violet by night), a magenta marquee in both, cyan as
    /// the one loud accent (ticks, group tabs, the chase lights), coin yellow for today. The rows are the quiet part: plain cards with
    /// grey dates, chips only for late and today, no project tags. Green stays done and live only.
    static let arcade: Theme = {
        let silom = FontFamily.named("Silom", fallback: .rounded)
        var t = Theme(
            id: "arcade",
            name: "Arcade",
            appearance: .matchSystem,
            palette: ThemePalette(light: arcadeInk(dark: false, ic: false), dark: arcadeInk(dark: true, ic: false),
                                  lightContrast: arcadeInk(dark: false, ic: true), darkContrast: arcadeInk(dark: true, ic: true)),
            type: ThemeType(heading: silom, content: .rounded, chrome: .named("Menlo", fallback: .monospaced),
                            sizes: .init(title: 24, body: 15, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 3),
                            bodyLineStep: 21, firstLineHeight: 19,
                            weights: .init(regular: .medium, medium: .semibold, semibold: .bold, bold: .heavy),
                            labelCase: .uppercase, digits: .tabularEverywhere),
            shape: ThemeShape(panelRadius: 7, pillRadius: 10, rowRadius: 7, cardRadius: 10,
                              buttonRadius: 6, compactButtonRadius: 5, actionButtonRadius: 6, fieldRadius: 7,
                              dragChipRadius: 7, flightRadius: 7,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 1.5,
                              tickStroke: 2, tickStrokeStrong: 2.5, cardEdge: 2, dropEdge: 2, focusRing: 2, ringStroke: 3,
                              tick: .pixelSquare, groupHeader: .filledTab),
            surface: SurfaceStyle(kind: .outlinedOffsetShadow,
                                  keyPanel: .init(wide: ShadowLayer(radius: 0, x: 6, y: 6, alpha: 1), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.2)),
                                  panel: .init(wide: ShadowLayer(radius: 0, x: 5, y: 5, alpha: 0.9), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.2)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 0, x: 5, y: 5, alpha: 1), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.2)),
                                  pill: .init(wide: ShadowLayer(radius: 0, x: 4, y: 4, alpha: 1), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.2)),
                                  dragChip: ShadowLayer(radius: 0, x: 3, y: 3, alpha: 0.9),
                                  dragChipDark: ShadowLayer(radius: 0, x: 3, y: 3, alpha: 1),
                                  outline: 2.5),
            // Quiet rows: every date is plain mono words (red when late, amber today, grey otherwise), no chips, no project tags.
            // The banner, the tabs and the hard shadows are the loud part; a row only shouts when it is late.
            dress: ThemeDress(dateLabel: .plainText, projectMarker: .none, workingCard: .largeTimer,
                              subtaskConnector: .guideLine, pillProgress: .pips),
            motion: .bouncy,
            glyphs: ThemeGlyphs(symbolScale: 1, capturePrompt: ">"))
        t.type.tracking = .init(heading: 1.5, content: 0, chrome: 0.5)
        t.type.casesButtons = true
        t.shape.doneGlyph = .star
        // Credit pips: one square cell per task.
        t.shape.pillBarWidth = 56
        t.shape.pillBarHeight = 8
        t.layout = ThemeLayout(rowHeight: 34, cardHeight: 54, tickSize: 18, groupHeaderHeight: 32, gutter: 18, groupGap: 12, blockGap: 14)

        // The skeleton: marquee on top with the field under it, every group a cabinet panel with a cyan title tab, every row a card.
        // The containers sit close to the body's own colour so the white cards and the cyan tab are what reads; the card's hard
        // shadow is 2 pt across so it ends flush with the container's edge instead of poking past it.
        t.structure = ThemeStructure(
            header: .banner(BannerHeader(fill: .same(marquee), text: .same(.white))),
            rows: .cards(CardRows(gap: 6, fill: .ink(\.buttonFill), radius: 7, outline: false,
                                  shadow: ShadowLayer(radius: 0, x: 2, y: 3, alpha: 1))),
            groups: .contained(ContainedGroups(fill: .fixed(light: rgb(214, 206, 248).opacity(0.45), dark: rgb(70, 50, 140).opacity(0.38)),
                                               strip: .fixed(light: rgb(224, 219, 248), dark: rgb(42, 31, 88)),
                                               outline: false, radius: 10)),
            captureAt: .top, captureForm: .field, dateLine: .trailing, tickSide: .trailing,
            pill: .tab(PillTab(fill: .fixed(light: navy, dark: rgb(44, 32, 88)))))

        let cyanLight = rgb(0, 150, 210)
        // One chase colour per appearance: marquee pink on the pale body, cyan on the night one.
        let bulb = SceneryColor.fixed(light: marquee, dark: cyan)
        t.scenery = ThemeScenery(
            panel: [
                // Cabinet side art: chevrons marching down the body, faint, and quick enough to see move between two glances.
                SceneryLayer(.pattern(.init(style: .chevrons, color: .fixed(light: marquee, dark: cyan), spacing: 24, lineWidth: 2, angle: 0, speed: 34)),
                             opacity: 0.1),
                // Attract-mode pixels rising up the cabinet, blinking in steps: seen in the gutters and the gaps between cards.
                SceneryLayer(.particles(.init(style: .sparks, count: 64, seed: 11,
                                              colors: [.fixed(light: cyanLight, dark: cyan), .fixed(light: marquee, dark: rgb(255, 90, 200))],
                                              speed: 44, direction: -90, drift: 6, minSize: 3, maxSize: 4.5, speedSpread: 0.7, intensity: 1.2)),
                             opacity: 0.9),
                // Marquee bulbs: short bright dashes chasing round the inside of the frame, one colour, 4 pt in (inside the 2.5 pt
                // outline, outside the 6 pt container inset). They pass behind the banner at the top, like lights round a sign.
                SceneryLayer(.edgeChase(.init(colors: [bulb], lights: 8, length: 0.065, speed: 0.12, width: 3, cornerRadius: 7, inset: 3.5,
                                              intensity: 1.6)),
                             clearOfWords: true),
            ],
            pill: [
                SceneryLayer(.pattern(.init(style: .stripes, color: .fixed(light: marquee, dark: cyan), spacing: 12, lineWidth: 3, angle: 45, speed: 18)),
                             opacity: 0.08),
                SceneryLayer(.edgeChase(.init(colors: [bulb], lights: 4, length: 0.06, speed: 0.22, width: 2, cornerRadius: 10, inset: 3.5,
                                              intensity: 1.5)),
                             clearOfWords: true),
            ],
            scrim: nil,
            extremes: [.fixed(light: rgb(247, 245, 255), dark: rgb(20, 14, 42)), .fixed(light: rgb(214, 200, 236), dark: rgb(40, 54, 92))])
        let score = SceneryColor.fixed(light: marquee, dark: rgb(255, 120, 215))
        t.effects = ThemeEffects(
            glow: GlowStyle(radius: 5, opacity: 0.5, accents: true, heading: false, panelEdge: false, pillEdge: false, edgeColor: .ink(\.accent)),
            // Fireworks out of the tick, fanning back along the row, then "+100" popping over the tick and sliding left over the
            // row's end (Undo, the empty room before it), held, then gone. Both stay inside the row: neighbours never flash.
            completion: CompletionEffect(kind: .fireworks,
                                         colors: [.same(marquee), .fixed(light: cyanLight, dark: cyan), .fixed(light: navy, dark: .white)],
                                         duration: 0.8, count: 64, scale: 1.2, origin: .tick, reach: 80, clip: .row, direction: 180, gravity: 4,
                                         then: .init(kind: .scorePop, delay: 0.1, duration: 1.3, colors: [score], origin: .tick),
                                         text: "+100", intensity: 1.5),
            motion: ThemeMotionStyle(.springy, hover: .lift, count: .roll, intensity: 1),
            arrival: .pixelate(cell: 14),
            pill: PillLife(beat: 0.9))
        return t
    }()

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
    private static let cyan = Color(red: 0, green: 228 / 255, blue: 1)
    /// The marquee: deep enough that white words on it pass in both appearances.
    private static let marquee = Color(red: 200 / 255, green: 0, blue: 120 / 255)
    private static let coin = Color(red: 1, green: 212 / 255, blue: 36 / 255)
    private static let navy = Color(red: 24 / 255, green: 18 / 255, blue: 56 / 255)

    private static func arcadeInk(dark: Bool, ic: Bool) -> Ink {
        if dark {
            let surface = rgb(20, 14, 42)
            return Ink(isDark: true, increaseContrast: ic,
                       primary: ic ? .white : rgb(244, 242, 255),
                       secondary: ic ? rgb(222, 218, 248) : rgb(178, 172, 220),
                       accent: cyan,
                       amber: coin,
                       red: rgb(255, 110, 100),
                       green: rgb(64, 255, 140),
                       surface: surface,
                       // A lilac ink line round the cabinet at night, as navy is by day; the marquee and the chase are the pink and cyan.
                       rim: ic ? rgb(170, 150, 250) : rgb(116, 96, 214),
                       // Solid, so the field and the hover sit on a plain ground, never on the moving chevrons.
                       wash: rgb(50, 38, 98),
                       cursorFill: cyan.opacity(0.14),
                       rule: ic ? rgb(170, 150, 240) : rgb(132, 112, 210),
                       buttonFill: rgb(40, 30, 80),
                       onAccent: surface,
                       dropFill: cyan.opacity(0.2),
                       attentionFill: coin.opacity(0.12),
                       ringTrack: cyan.opacity(ic ? 0.6 : 0.3),
                       // Deep violet at night under the lilac line, as navy is by day: one shadow hue, the panel's and every card's.
                       shadow: rgb(70, 46, 160),
                       projectDots: [rgb(120, 140, 220), rgb(150, 130, 220), rgb(110, 170, 200), rgb(160, 160, 190),
                                     rgb(130, 120, 200), rgb(100, 150, 220), rgb(170, 150, 210), rgb(120, 140, 160)])
        }
        let surface = rgb(247, 245, 255)
        return Ink(isDark: false, increaseContrast: ic,
                   primary: navy,
                   secondary: ic ? rgb(40, 34, 80) : rgb(78, 72, 118),
                   accent: rgb(0, 150, 210),
                   amber: rgb(134, 76, 0),
                   red: rgb(182, 10, 52),
                   green: rgb(0, 136, 70),
                   surface: surface,
                   rim: navy,
                   // Solid pale lilac: the field and the hover sit on it, never on the moving chevrons.
                   wash: rgb(234, 230, 252),
                   cursorFill: rgb(0, 150, 210).opacity(0.14),
                   rule: navy,
                   buttonFill: .white,
                   onAccent: navy,
                   dropFill: rgb(0, 150, 210).opacity(0.18),
                   attentionFill: rgb(134, 76, 0).opacity(0.1),
                   ringTrack: rgb(160, 200, 230),
                   // Ink by day: the panel's and every card's hard shadow.
                   shadow: navy,
                   projectDots: [rgb(70, 90, 170), rgb(100, 80, 170), rgb(50, 120, 150), rgb(100, 100, 130),
                                 rgb(80, 70, 150), rgb(40, 100, 170), rgb(120, 100, 160), rgb(70, 90, 110)])
    }
}
