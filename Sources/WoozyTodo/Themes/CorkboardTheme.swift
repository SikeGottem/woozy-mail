// Corkboard: a framed cork pinboard. A huge marker numeral of what's left, every task its own tilted sticky note with a coloured edge and the tick at its end, the Add field pinned under the heading as an index card, label-tape group headers, a swaying pool of light and rising dust over the cork, notes that bounce in and lift on hover, and a DONE stamp thumped on when one is ticked. Light by day, a warm lamp-lit cork at night.
import SwiftUI

extension Theme {
    static let corkboard: Theme = {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

        // The board. Day: tan cork. Night: the same cork under a desk lamp, dim and warm.
        let corkDay = rgb(206, 169, 123)
        let corkNight = rgb(74, 51, 33)
        // Marker ink: navy by day, a pale chalky blue at night. It is the accent (ticks, the label tape, the stamp).
        let markerDay = rgb(28, 48, 128)
        let markerNight = rgb(164, 198, 255)

        func ink(_ dark: Bool, _ ic: Bool) -> Ink {
            if dark {
                let secondary = ic ? rgb(248, 242, 232) : rgb(246, 240, 230)
                return Ink(isDark: true, increaseContrast: ic,
                           primary: ic ? .white : rgb(252, 245, 232),
                           secondary: secondary,
                           accent: markerNight,
                           amber: rgb(255, 208, 122),
                           red: rgb(255, 152, 142),
                           green: rgb(144, 228, 152),
                           surface: corkNight,
                           rim: rgb(20, 12, 6).opacity(ic ? 0.9 : 0.7),
                           wash: rgb(255, 236, 205).opacity(ic ? 0.2 : 0.13),
                           cursorFill: markerNight.opacity(0.18),
                           rule: rgb(255, 236, 205).opacity(ic ? 0.6 : 0.22),
                           buttonFill: rgb(104, 80, 56),
                           onAccent: rgb(26, 20, 16),
                           dropFill: markerNight.opacity(0.2),
                           attentionFill: rgb(255, 208, 122).opacity(0.14),
                           ringTrack: secondary.opacity(ic ? 0.5 : 0.32),
                           shadow: .black,
                           projectDots: [rgb(130, 176, 255), rgb(186, 156, 255), rgb(100, 206, 222), rgb(160, 170, 200),
                                         rgb(146, 140, 255), rgb(196, 182, 226)])
            }
            let secondary = ic ? rgb(40, 28, 18) : rgb(62, 42, 26)
            return Ink(isDark: false, increaseContrast: ic,
                       primary: ic ? .black : rgb(32, 23, 15),
                       secondary: secondary,
                       accent: markerDay,
                       amber: rgb(100, 52, 0),
                       red: rgb(134, 12, 12),
                       green: rgb(10, 78, 32),
                       surface: corkDay,
                       rim: rgb(92, 58, 28).opacity(ic ? 0.95 : 0.75),
                       wash: rgb(255, 251, 240).opacity(ic ? 0.8 : 0.66),
                       cursorFill: markerDay.opacity(0.16),
                       rule: rgb(70, 46, 24).opacity(ic ? 0.7 : 0.32),
                       buttonFill: rgb(230, 206, 166),
                       onAccent: .white,
                       dropFill: markerDay.opacity(0.18),
                       attentionFill: rgb(100, 52, 0).opacity(0.12),
                       ringTrack: secondary.opacity(ic ? 0.5 : 0.3),
                       shadow: rgb(40, 24, 10),
                       projectDots: [rgb(20, 90, 200), rgb(110, 60, 180), rgb(0, 110, 130), rgb(70, 84, 112),
                                     rgb(60, 70, 190), rgb(120, 96, 150)])
        }

        var t = Theme(
            id: "corkboard",
            name: "Corkboard",
            appearance: .matchSystem,
            palette: ThemePalette(light: ink(false, false), dark: ink(true, false), lightContrast: ink(false, true), darkContrast: ink(true, true)),
            type: ThemeType(heading: .named("Marker Felt", fallback: .rounded),
                            content: .named("Noteworthy", fallback: .rounded),
                            chrome: .rounded,
                            sizes: .init(title: 26, body: 16, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 2),
                            bodyLineStep: 22, firstLineHeight: 21,
                            weights: .init(regular: .regular, medium: .medium, semibold: .semibold, bold: .bold),
                            labelCase: .uppercase, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 14, pillRadius: nil, rowRadius: 3, cardRadius: 6,
                              buttonRadius: 8, compactButtonRadius: 6, actionButtonRadius: 8, fieldRadius: 4,
                              dragChipRadius: 4, flightRadius: 4,
                              hairline: 1.5, hairlineContrast: 2, ruleWidth: 1,
                              tickStroke: 2.2, tickStrokeStrong: 2.6, cardEdge: 1, dropEdge: 1.5, focusRing: 2, ringStroke: 2.5,
                              tick: .handDrawnCircle, groupHeader: .filledTab),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 22, y: 12, alpha: 0.32), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.3)),
                                  panel: .init(wide: ShadowLayer(radius: 18, y: 9, alpha: 0.26), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.25)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 14, y: 7, alpha: 0.3), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.25)),
                                  pill: .init(wide: ShadowLayer(radius: 8, y: 3, alpha: 0.24), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.2)),
                                  dragChip: ShadowLayer(radius: 10, y: 6, alpha: 0.3),
                                  dragChipDark: ShadowLayer(radius: 10, y: 6, alpha: 0.5)),
            dress: ThemeDress(dateLabel: .plainText, projectMarker: .leadingBar, workingCard: .nowPlaying,
                              subtaskConnector: .indentOnly, pillProgress: .pips),
            motion: .bouncy,
            glyphs: ThemeGlyphs(symbolScale: 1, capturePrompt: nil))

        t.type.tracking = .init(heading: 0.5, content: 0, chrome: 0.5)
        // The numeral in marker: navy into a deeper ink by day, chalk cream into pale blue at night.
        t.type.headingGradient = HeadingGradient(from: .fixed(light: rgb(20, 34, 98), dark: rgb(255, 238, 200)),
                                                 to: .fixed(light: rgb(52, 26, 92), dark: rgb(230, 240, 255)))
        t.shape.doneGlyph = .check
        t.shape.pillBarWidth = 40
        t.shape.pillBarHeight = 8
        // The wooden frame: a bevel lit from the top left.
        t.surface.edge = .innerBevel(depth: 3, light: .fixed(light: rgb(255, 236, 200).opacity(0.55), dark: rgb(150, 112, 78).opacity(0.5)),
                                     dark: .fixed(light: rgb(84, 50, 20).opacity(0.5), dark: rgb(0, 0, 0).opacity(0.55)))
        t.layout = ThemeLayout(rowHeight: 38, cardHeight: 52, tickSize: 20, groupHeaderHeight: 32, gutter: 22, groupGap: 12, blockGap: 14)

        // Sticky notes: lilac, pink, sky and canary, the classic pad colours. Pale by day; under the lamp at night deep and saturated
        // enough that each still reads as its colour against the dark cork, never as a grey card.
        // (Canary last: the slot most rows land in, so the board reads yellow first, like a real one.)
        let notes: [SceneryColor] = [.fixed(light: rgb(228, 216, 255), dark: rgb(84, 66, 124)),
                                     .fixed(light: rgb(255, 204, 214), dark: rgb(112, 48, 68)),
                                     .fixed(light: rgb(198, 226, 255), dark: rgb(36, 70, 114)),
                                     .fixed(light: rgb(255, 236, 128), dark: rgb(114, 94, 26))]
        // Each note pinned at its own angle (the tilt's ceiling), with room around it like paper on a board.
        t.structure = ThemeStructure(header: .hero(HeroHeader(figure: .remaining, size: 72)),
                                     rows: .notes(NoteRows(colors: notes, rotation: 2, gap: 12)),
                                     groups: .inline, captureAt: .top, captureForm: .field,
                                     dateLine: .trailing, tickSide: .trailing,
                                     // A strip of masking tape across the pill's leading end, holding the day's pips.
                                     pill: .tab(PillTab(fill: .fixed(light: rgb(240, 226, 186), dark: rgb(104, 84, 58)))))

        // The light on the board: a warm pool from the window by day, from a desk lamp at night (kept dim so pale words stay readable).
        let pool = SceneryColor.fixed(light: rgb(255, 250, 232), dark: rgb(84, 56, 28))
        let lamp = SceneryColor.fixed(light: rgb(255, 250, 236), dark: rgb(100, 68, 38))
        // Motes are specks: bright one by one, yet they average out to almost nothing behind the words.
        let mote = SceneryColor.fixed(light: rgb(255, 253, 244), dark: rgb(226, 190, 140))
        t.scenery = ThemeScenery(
            panel: [
                // The cork: a little lighter at the top where the light falls.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.fixed(light: rgb(214, 178, 132), dark: rgb(84, 59, 38)), 0),
                                                     SceneryStop(.fixed(light: corkDay, dark: corkNight), 0.5),
                                                     SceneryStop(.fixed(light: rgb(198, 160, 114), dark: rgb(64, 44, 28)), 1)], angle: 90)),
                // Its grain: dark granules and pale ones, coarse enough to read as cork at night too.
                SceneryLayer(.grain(.init(style: .speckle, density: 10, minSize: 0.6, maxSize: 1.9,
                                          colors: [.fixed(light: rgb(124, 84, 46), dark: rgb(30, 18, 8))], seed: 4)), opacity: 0.65),
                SceneryLayer(.grain(.init(style: .speckle, density: 6, minSize: 0.5, maxSize: 1.4,
                                          colors: [.fixed(light: rgb(242, 216, 178), dark: rgb(150, 116, 80))], seed: 11)), opacity: 0.7),
                // Moving, slow: the lamp (the window by day) breathing at the top.
                SceneryLayer(.pulse(.init(style: .glow, color: lamp, center: UnitPoint(x: 0.78, y: 0.0), radius: 0.62, period: 3.5,
                                          low: 0.15, high: 0.85, intensity: 1.6)), opacity: 1, region: .topBand(260), blend: .screen),
                // The pool of light swaying across the board, as a hanging lamp (or a branch outside the window) moves.
                SceneryLayer(.blobs(.init(count: 2, seed: 8, colors: [pool], minRadius: 0.3, maxRadius: 0.42, speed: 0.12, drift: 0.3)),
                             opacity: 0.95, blend: .screen),
                // Dust motes rising through the light, shifting with the pointer.
                SceneryLayer(.particles(.init(style: .dust, count: 56, seed: 7, colors: [mote], speed: 12, direction: -75, drift: 14,
                                              minSize: 0.8, maxSize: 1.7, intensity: 2)), parallax: 8),
            ],
            pill: [
                SceneryLayer(.grain(.init(style: .speckle, density: 9, minSize: 0.6, maxSize: 1.6,
                                          colors: [.fixed(light: rgb(124, 84, 46), dark: rgb(30, 18, 8))], seed: 4)), opacity: 0.55),
                SceneryLayer(.particles(.init(style: .dust, count: 12, seed: 3, colors: [mote], speed: 5, direction: -70, drift: 8,
                                              minSize: 0.7, maxSize: 1.4, intensity: 1.4))),
                SceneryLayer(.sheen(.init(color: lamp, period: 5, sweep: 1.3, width: 0.35, angle: 22, intensity: 1.6, delay: 1.5))),
            ],
            scrim: nil,
            extremes: [.fixed(light: rgb(184, 148, 104), dark: rgb(50, 34, 22)), .fixed(light: rgb(255, 248, 230), dark: rgb(136, 100, 60))])

        t.effects = ThemeEffects(
            glow: nil,
            // A rubber DONE stamp in marker ink thumps down on the note: it slams in at twice its size, overshoots and settles,
            // knocking out a few ink specks. Inside the note's row, on the title's end, never over Undo or the tick.
            completion: CompletionEffect(kind: .stamp,
                                         colors: [.fixed(light: markerDay, dark: markerNight)],
                                         duration: 1.1, scale: 1.45, clip: .row, direction: -7,
                                         text: "DONE", intensity: 1.5),
            motion: ThemeMotionStyle(.bouncy, hover: .lift, count: .roll, stagger: 0.06, intensity: 1.15),
            arrival: .flip,
            pill: PillLife(beat: 0.8))
        return t
    }()
}
