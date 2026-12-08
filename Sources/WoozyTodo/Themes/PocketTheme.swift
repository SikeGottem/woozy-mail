// Pocket: a generic four-shade handheld LCD game. Olive glass in a bezel, a status bar, a ruled menu grid, pixel tabs, sparks that step, rows that shatter and score.
import SwiftUI

extension Theme {
    /// The four shades every pixel of this theme is drawn in, lightest first: the lit ground, the mid shade, the dark shade, the darkest.
    /// State lives in fill and shape, not hue: late is a darkest block (reverse video), today a dark block, any other date plain words.
    enum PocketShade {
        static let ground = Color(red: 196 / 255, green: 207 / 255, blue: 154 / 255)   // #C4CF9A
        static let mid = Color(red: 139 / 255, green: 154 / 255, blue: 92 / 255)       // #8B9A5C
        static let dark = Color(red: 60 / 255, green: 74 / 255, blue: 34 / 255)        // #3C4A22
        static let darkest = Color(red: 19 / 255, green: 28 / 255, blue: 12 / 255)     // #131C0C
        /// The status bar: the mid shade, a clear step darker than the glass, still 5.7:1 under the darkest words.
        static let bar = Color(red: 139 / 255, green: 154 / 255, blue: 92 / 255)       // #8B9A5C, the mid shade
    }

    static let pocket: Theme = {
        let blocky = FontFamily.named("Silom", fallback: .monospaced)
        let mono = FontFamily.named("Monaco", fallback: .monospaced)
        let chrome = FontFamily.named("Menlo", fallback: .monospaced)
        var t = Theme(
            id: "pocket",
            name: "Pocket",
            appearance: .alwaysLight,
            palette: ThemePalette(light: pocketInk(increaseContrast: false),
                                  dark: pocketInk(increaseContrast: false),
                                  lightContrast: pocketInk(increaseContrast: true),
                                  darkContrast: pocketInk(increaseContrast: true)),
            type: ThemeType(heading: blocky, content: mono, chrome: chrome,
                            sizes: .init(title: 20, body: 13, note: 14),
                            lineSpacing: .init(title: 1, body: 2, note: 1),
                            bodyLineStep: 18, firstLineHeight: 16,
                            weights: .init(regular: .regular, medium: .bold, semibold: .bold, bold: .bold),
                            labelCase: .uppercase, digits: .tabularEverywhere),
            shape: ThemeShape(panelRadius: 4, pillRadius: 3, rowRadius: 1, cardRadius: 1,
                              buttonRadius: 1, compactButtonRadius: 1, actionButtonRadius: 2, fieldRadius: 2,
                              dragChipRadius: 2, flightRadius: 1,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 2,
                              tickStroke: 2, tickStrokeStrong: 2, cardEdge: 2, dropEdge: 2, focusRing: 2, ringStroke: 2.5,
                              tick: .pixelSquare, groupHeader: .labelRuleCount,
                              pillBarWidth: 48, pillBarHeight: 8, doneGlyph: .filled),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 4, y: 2, alpha: 0.3), tight: ShadowLayer(radius: 0, y: 1, alpha: 0.25)),
                                  panel: .init(wide: ShadowLayer(radius: 4, y: 2, alpha: 0.24), tight: ShadowLayer(radius: 0, y: 1, alpha: 0.2)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 4, y: 2, alpha: 0.28), tight: ShadowLayer(radius: 0, y: 1, alpha: 0.22)),
                                  pill: .init(wide: ShadowLayer(radius: 3, y: 2, alpha: 0.22), tight: ShadowLayer(radius: 0, y: 1, alpha: 0.18)),
                                  dragChip: ShadowLayer(radius: 0, x: 2, y: 2, alpha: 0.35),
                                  dragChipDark: ShadowLayer(radius: 0, x: 2, y: 2, alpha: 0.35)),
            dress: ThemeDress(dateLabel: .filledChip, projectMarker: .none, workingCard: .largeTimer,
                              subtaskConnector: .elbow, pillProgress: .pips),
            motion: .instant,
            glyphs: ThemeGlyphs(symbolScale: 0.9, capturePrompt: nil))
        t.type.tracking = .init(heading: 1, content: 0, chrome: 0.5)
        t.type.casesButtons = true
        t.type.ellipsis = "..."
        // Set into a bezel, two steps: the rim is a 1 pt darkest line, and inside it a 3 pt dark lip (deeper top-left, as if recessed).
        t.surface.edge = .innerBevel(depth: 3, light: .same(PocketShade.dark.opacity(0.45)), dark: .same(PocketShade.dark.opacity(0.3)))
        t.shape.groupHeader = .filledTab
        t.layout = ThemeLayout(rowHeight: 32, cardHeight: 50, tickSize: 14, groupHeaderHeight: 28, gutter: 16, groupGap: 10, blockGap: 12)

        // The skeleton of a handheld game screen: a status bar across the top in the deep mid shade, the list as a ruled menu grid with
        // no column rule (a menu, not a ledger), each group on a pixel tab, the entry field at the foot, and the pill's progress in its
        // own cartridge-label block.
        t.structure = ThemeStructure(header: .statusBar(StatusBarHeader(fill: .same(PocketShade.bar))),
                                     rows: .boxed(BoxedRows(color: .same(PocketShade.dark), lineWidth: 1.5, columnRule: false)),
                                     groups: .inline, captureAt: .bottom, captureForm: .field, dateLine: .trailing, tickSide: .leading,
                                     pill: .tab(PillTab(fill: .same(PocketShade.mid))))

        // Every moving thing here is hard-edged: whole-point pixels blinking in steps, LED blocks, a crisp refresh line. No soft washes.
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.pixelMatrix(pitch: 3, lineWidth: 0.6, color: .same(PocketShade.dark)), opacity: 0.3),
                // The quick layer: stray pixels in the dark shade rising and blinking on and off in steps. 5 to 6 pt blocks, so they read as
                // pixels, never as a full stop beside a word.
                SceneryLayer(.particles(.init(style: .sparks, count: 90, seed: 7, colors: [.same(PocketShade.dark)],
                                              speed: 26, direction: -90, drift: 5, minSize: 5, maxSize: 6)), opacity: 0.6),
                // The slow layer, over the quick one: big dead pixels in the mid shade drifting up the glass. Nearly opaque, so where one
                // covers a dark spark the square is never darker than the mid shade.
                SceneryLayer(.particles(.init(style: .sparks, count: 26, seed: 41, colors: [.same(PocketShade.mid)],
                                              speed: 9, direction: -90, drift: 2, minSize: 8, maxSize: 8)), opacity: 0.9),
                // A sound meter of LED blocks along the foot, behind the entry field, in the mid shade.
                SceneryLayer(.equalizer(.init(style: .bars, colors: [.same(PocketShade.mid)], bars: 22, gap: 4,
                                              height: 0.95, speed: 1.4, segments: 6)), opacity: 0.7, region: .bottomBand(28)),
            ],
            pill: [
                SceneryLayer(.pixelMatrix(pitch: 3, lineWidth: 0.6, color: .same(PocketShade.dark)), opacity: 0.3),
                SceneryLayer(.particles(.init(style: .sparks, count: 22, seed: 3, colors: [.same(PocketShade.dark)], speed: 12, direction: -90,
                                              drift: 3, minSize: 3, maxSize: 4)), opacity: 0.6),
            ],
            scrim: nil,
            // The dark extreme is the worst moment as an 8 pt average: a spark over a lit LED block over the pixel matrix.
            extremes: [.same(PocketShade.ground), .same(Color(red: 124 / 255, green: 138 / 255, blue: 81 / 255))])
        // A tick breaks the title into a checker of pixels that crumble and drop through the row's floor (clipped to the row, so nothing
        // lands on a neighbour), then a big +1 pops in place in the gap beside the filled box and holds there.
        // `reach` is tiny on purpose: the stages share it, and it keeps the +1 from travelling onto the title.
        t.effects = ThemeEffects(glow: nil,
                                 completion: CompletionEffect(kind: .shatter, colors: [.same(PocketShade.dark), .same(PocketShade.mid)],
                                                              duration: 0.7, count: 26, scale: 1.1, origin: .title, reach: 0.1, clip: .row,
                                                              gravity: 34,
                                                              then: .init(kind: .scorePop, delay: 0.22, duration: 1.15,
                                                                          colors: [.same(PocketShade.darkest)], origin: .tick),
                                                              text: "+1", intensity: 0.9),
                                 motion: ThemeMotionStyle(.mechanical, hover: .slide, count: .step),
                                 arrival: .pixelate(cell: 12),
                                 pill: PillLife(beat: 0.7))
        return t
    }()

    /// Every role in one of the four shades. Increase Contrast keeps the ramp and firms the edges and quiet fills.
    private static func pocketInk(increaseContrast ic: Bool) -> Ink {
        let s = PocketShade.self
        return Ink(isDark: false, increaseContrast: ic,
                   primary: s.darkest,
                   // Darkest too: the tick's resting edge is drawn at half of this (a crisp dark outline, not a faint mid one), and the pill's
                   // "late" words take it, so late is never the quietest text there. Hierarchy comes from type and fill, not shade.
                   secondary: s.darkest,
                   accent: s.darkest,
                   amber: s.dark,
                   red: s.darkest,
                   green: s.darkest,
                   surface: s.ground,
                   rim: s.darkest,
                   wash: s.mid.opacity(ic ? 0.6 : 0.5),
                   cursorFill: s.mid,
                   rule: ic ? s.dark : s.mid,
                   buttonFill: s.mid.opacity(0.45),
                   onAccent: s.ground,
                   dropFill: s.mid.opacity(0.4),
                   attentionFill: s.mid.opacity(0.3),
                   ringTrack: s.dark,
                   shadow: s.darkest,
                   projectDots: [s.dark, s.mid, s.dark, s.mid, s.dark, s.mid, s.dark, s.mid])
    }
}
