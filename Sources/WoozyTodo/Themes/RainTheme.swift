// Rain: an always-dark rainy window at night. Deep blue-grey glass, blurred city lights behind it, slanting rain, drops sliding down the pane, fog drifting past and ripples along the sill; tasks on frosted panes under a soft day figure; a ripple runs along the pane from the tick when one is done.
import SwiftUI

extension Theme {
    static let rain: Theme = {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        // The glass: a deep blue-grey, a little lighter at the top where the sky's glow comes through.
        let night = rgb(17, 23, 34)
        let sky = rgb(30, 40, 60)
        let sill = rgb(12, 17, 26)
        // The rain and the light on the water: pale, cool blue, and a brighter catch-light for the near streaks.
        let drop = rgb(178, 206, 240)
        let glint = rgb(222, 236, 255)
        let mist = rgb(104, 126, 164)
        // The city through wet glass: a few warm and cool lights, blurred. Scenery only; amber in the rows still means today.
        let lamp = rgb(232, 170, 110)
        let neon = rgb(120, 150, 230)
        let accent = rgb(150, 196, 255)

        func ink(_ ic: Bool) -> Ink {
            let primary = ic ? Color.white : rgb(240, 244, 250)
            let secondary = ic ? rgb(222, 232, 244) : rgb(214, 228, 248)
            return Ink(isDark: true, increaseContrast: ic,
                       primary: primary,
                       secondary: secondary,
                       accent: accent,
                       amber: rgb(255, 206, 116),
                       red: rgb(255, 152, 164),
                       green: rgb(128, 232, 166),
                       surface: night,
                       rim: accent.opacity(ic ? 0.85 : 0.34),
                       // The hover pane and the add field: frosted glass, clearly lighter than the window behind.
                       wash: rgb(190, 214, 245).opacity(ic ? 0.14 : 0.1),
                       cursorFill: accent.opacity(0.16),
                       rule: rgb(170, 196, 230).opacity(ic ? 0.6 : 0.2),
                       buttonFill: rgb(190, 214, 245).opacity(ic ? 0.22 : 0.1),
                       onAccent: night,
                       dropFill: accent.opacity(0.18),
                       attentionFill: accent.opacity(0.08),
                       ringTrack: rgb(170, 196, 230).opacity(ic ? 0.4 : 0.2),
                       shadow: .black,
                       projectDots: [rgb(120, 170, 255), rgb(170, 146, 255), rgb(96, 204, 224), rgb(146, 160, 255),
                                     rgb(156, 172, 196), rgb(190, 174, 224), rgb(112, 212, 240), rgb(204, 156, 240)])
        }

        var t = Theme(
            id: "rain",
            name: "Rain",
            appearance: .alwaysDark,
            palette: ThemePalette(light: ink(false), dark: ink(false), lightContrast: ink(true), darkContrast: ink(true)),
            type: ThemeType(heading: .named("Palatino", fallback: .serif),
                            content: .rounded,
                            chrome: .rounded,
                            sizes: .init(title: 26, body: 16, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 2),
                            bodyLineStep: 22, firstLineHeight: 21,
                            // Soft: nothing heavier than medium, so the panes and the rain carry the weight, not the type.
                            weights: .init(regular: .regular, medium: .medium, semibold: .medium, bold: .medium),
                            labelCase: .lowercase, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 22, pillRadius: nil, rowRadius: 12, cardRadius: 14,
                              buttonRadius: 9, compactButtonRadius: 8, actionButtonRadius: 10, fieldRadius: 14,
                              dragChipRadius: 12, flightRadius: 7,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 0.75,
                              tickStroke: 1.5, tickStrokeStrong: 1.75, cardEdge: 1, dropEdge: 1.5, focusRing: 1.5, ringStroke: 2,
                              // A small frosted tag names each group: the line under the day figure is never an empty rule.
                              tick: .circle, groupHeader: .filledTab),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 32, y: 16, alpha: 0.5), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.3)),
                                  panel: .init(wide: ShadowLayer(radius: 26, y: 12, alpha: 0.42), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.25)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 16, y: 8, alpha: 0.42), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.25)),
                                  pill: .init(wide: ShadowLayer(radius: 10, y: 4, alpha: 0.32), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.2)),
                                  dragChip: ShadowLayer(radius: 12, y: 5, alpha: 0.5),
                                  dragChipDark: ShadowLayer(radius: 12, y: 5, alpha: 0.55)),
            // The project's colour runs down the pane's leading edge, so every date ends on one column and titles keep the dot's room.
            dress: ThemeDress(dateLabel: .plainText, projectMarker: .leadingBar, workingCard: .nowPlaying,
                              subtaskConnector: .guideLine, pillProgress: .ring),
            motion: .calm,
            glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: nil))

        t.type.tracking = .init(heading: 0.5, content: 0, chrome: 0.2)
        t.type.headingGradient = HeadingGradient(from: .same(rgb(232, 242, 255)), to: .same(rgb(220, 232, 255)))
        t.layout = ThemeLayout(rowHeight: 36, cardHeight: 52, tickSize: 17, groupHeaderHeight: 28, gutter: 18, groupGap: 12, blockGap: 12)
        // The window frame: light catching the glass's top edge, fading round to a faint line at the sill.
        t.surface.edge = .gradientRim(width: 1.25, colors: [.same(glint.opacity(0.7)), .same(drop.opacity(0.3)), .same(drop.opacity(0.12))])

        // The skeleton: a big soft day figure, every task on its own frosted pane of glass with its date at the pane's end,
        // tagged groups between them, the field on the sill.
        t.structure = ThemeStructure(header: .hero(HeroHeader(figure: .dayOfMonth, size: 60)),
                                     rows: .cards(CardRows(gap: 7, fill: .same(rgb(160, 188, 228).opacity(0.1)), radius: 12, outline: true,
                                                           shadow: ShadowLayer(radius: 3, y: 1, alpha: 0.2))),
                                     groups: .inline, captureAt: .bottom, captureForm: .field,
                                     dateLine: .trailing, tickSide: .leading, pill: .standard)

        t.scenery = ThemeScenery(
            panel: [
                // The glass, lit faintly from above.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(sky), 0), SceneryStop(.same(night), 0.45), SceneryStop(.same(sill), 1)],
                                             angle: 90)),
                // A street lamp outside, top right: the warm thing that makes the night cosy. Kept in a band so it stays put.
                SceneryLayer(.radialGradient(stops: [SceneryStop(.same(lamp.opacity(0.7)), 0), SceneryStop(.same(lamp.opacity(0.18)), 0.45),
                                                     SceneryStop(.same(lamp.opacity(0)), 1)],
                                             center: UnitPoint(x: 0.92, y: 0.06), radius: 0.36),
                             opacity: 0.22, region: .topBand(260)),
                // Cool light from the sky pooled behind the day figure.
                SceneryLayer(.radialGradient(stops: [SceneryStop(.same(neon.opacity(0.55)), 0), SceneryStop(.same(neon.opacity(0)), 1)],
                                             center: UnitPoint(x: 0.14, y: 0.3), radius: 0.42),
                             opacity: 0.22, region: .topBand(200)),
                // City lights far behind the wet glass: soft discs, warm and cool, out of focus, wandering slowly. The first moving layer.
                SceneryLayer(.blobs(.init(count: 8, seed: 11, colors: [.same(lamp), .same(neon), .same(drop)], minRadius: 0.06, maxRadius: 0.14,
                                          speed: 0.05, bokeh: false, drift: 0.22)),
                             opacity: 0.22),
                // Fog drifting past the window, two banks: the slow layer.
                SceneryLayer(.fog(.init(colors: [.same(mist)], bands: 3, puffs: 6, seed: 7, speed: 24, centerY: 0.5, spread: 0.85, thickness: 0.24,
                                        intensity: 1.15)),
                             opacity: 0.65),
                // Far rain: fine, slower, many.
                SceneryLayer(.particles(.init(style: .rain, count: 110, seed: 5, colors: [.same(drop)], speed: 260, direction: 98, drift: 0,
                                              minSize: 0.9, maxSize: 1.4, speedSpread: 0.3, intensity: 1.1)),
                             opacity: 0.5),
                // Near rain: long, bright streaks slanting down fast: the quick layer.
                SceneryLayer(.particles(.init(style: .rain, count: 70, seed: 21, colors: [.same(drop), .same(glint)], speed: 440, direction: 101,
                                              drift: 0, minSize: 1.6, maxSize: 2.6, speedSpread: 0.4, intensity: 1.4)),
                             opacity: 0.8),
                // Drops on the glass itself: big, soft beads sliding slowly down the pane.
                SceneryLayer(.particles(.init(style: .bubbles, count: 14, seed: 33, colors: [.same(glint)], speed: 16, direction: 90, drift: 3,
                                              minSize: 2.6, maxSize: 5, speedSpread: 0.7, intensity: 0.85)),
                             opacity: 0.45),
                // Rain landing on the sill: ripples spreading round the add field, several at once.
                SceneryLayer(.caustics(.init(style: .rings, color: .same(glint), scale: 34, speed: 0.6, lineWidth: 1.3, seed: 23, intensity: 1.5)),
                             opacity: 0.9, region: .bottomBand(76)),
            ],
            pill: [
                // A lighter frosted pane than the panel's window.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(rgb(44, 58, 84)), 0), SceneryStop(.same(rgb(24, 32, 48)), 1)], angle: 90)),
                SceneryLayer(.particles(.init(style: .rain, count: 18, colors: [.same(glint)], speed: 220, direction: 100, drift: 0,
                                              minSize: 1, maxSize: 1.8, intensity: 1.3)),
                             opacity: 0.6),
                // Headlights from a passing car sliding across the glass every few seconds.
                SceneryLayer(.sheen(.init(color: .same(glint), period: 4.5, sweep: 1.2, width: 0.4, angle: 22, intensity: 1.5, delay: 0.6))),
            ],
            scrim: nil,
            extremes: [.same(sill), .same(rgb(78, 92, 118))])

        t.effects = ThemeEffects(glow: GlowStyle(radius: 8, opacity: 0.55, accents: true, heading: true, panelEdge: false, pillEdge: true,
                                                 edgeColor: .ink(\.accent)),
                                 // A drop landing on the pane: a ring runs out from the tick along its own row, then a small ripple settles.
                                 completion: CompletionEffect(kind: .shockwave, colors: [.same(glint), .same(accent)], duration: 0.8,
                                                              reach: 170, clip: .row,
                                                              then: .init(kind: .ripple, delay: 0.28, duration: 0.7), intensity: 1.2),
                                 motion: ThemeMotionStyle(.floaty, hover: .glow, intensity: 1.2),
                                 arrival: .wipe(degrees: 90),
                                 pill: PillLife(beat: 0.8))
        return t
    }()
}
