// Ember: an always-dark forge. A deep ember banner across the top, rows strung on a glowing rail inside dark coal slabs, embers rising through the panel over a breathing hearth glow and molten lava below the list; rows spring in and a tick throws sparks that fall as embers.
import SwiftUI

extension Theme {
    static let ember: Theme = {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        // The coal: near-black with a red cast. The slabs the groups sit in are a step warmer, their header strips another.
        let coal = rgb(19, 11, 9)
        // Translucent, so the hearth's glow and the embers show through them.
        let slab = rgb(255, 150, 100).opacity(0.06)
        let strip = rgb(255, 150, 100).opacity(0.075)
        // The fire. Flame carries the idea (ticks, rail, glow); the hot core is only in sparks and embers.
        let flame = rgb(255, 128, 52)
        let hot = rgb(255, 196, 96)
        let deep = rgb(150, 44, 14)
        let banner = rgb(132, 30, 12)
        // Metal at its hottest: done ticks, the live dot and timer, the working card's edge, and the banner's progress edge.
        let whiteHot = rgb(255, 230, 160)

        func ink(_ ic: Bool) -> Ink {
            let primary = ic ? Color.white : rgb(252, 238, 226)
            let secondary = ic ? rgb(246, 230, 218) : rgb(246, 226, 212)
            return Ink(isDark: true, increaseContrast: ic,
                       primary: primary,
                       secondary: secondary,
                       accent: flame,
                       // Today is a deep gold and late a crimson-rose, so neither reads as the flame.
                       amber: rgb(255, 192, 72),
                       red: rgb(255, 116, 132),
                       // Done and live are white-hot metal, not a cool green: the hottest thing in the forge. Only done and live use it.
                       green: whiteHot,
                       surface: coal,
                       rim: flame.opacity(ic ? 0.85 : 0.28),
                       // The field's glass and the hover: dark enough that the molten pool reads as lying behind the field.
                       wash: rgb(10, 5, 4).opacity(ic ? 0.85 : 0.55),
                       cursorFill: flame.opacity(0.16),
                       rule: rgb(255, 170, 120).opacity(ic ? 0.6 : 0.14),
                       buttonFill: rgb(255, 190, 150).opacity(ic ? 0.22 : 0.09),
                       onAccent: coal,
                       dropFill: flame.opacity(0.2),
                       attentionFill: flame.opacity(0.1),
                       ringTrack: rgb(255, 190, 150).opacity(ic ? 0.4 : 0.16),
                       shadow: .black,
                       // Project bars are ash, slate, smoke and dusty mauve: quiet, neutral-to-cool, never a second fire colour.
                       projectDots: [rgb(176, 166, 160), rgb(150, 156, 176), rgb(178, 150, 172), rgb(206, 196, 182),
                                     rgb(136, 150, 160), rgb(164, 150, 190), rgb(190, 178, 196), rgb(150, 140, 134)])
        }

        let condensed = FontFamily.named("Avenir Next Condensed", fallback: .system)
        var t = Theme(
            id: "ember",
            name: "Ember",
            appearance: .alwaysDark,
            palette: ThemePalette(light: ink(false), dark: ink(false), lightContrast: ink(true), darkContrast: ink(true)),
            type: ThemeType(heading: condensed,
                            content: .system,
                            chrome: condensed,
                            sizes: .init(title: 26, body: 16, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 2),
                            bodyLineStep: 22, firstLineHeight: 21,
                            weights: .init(regular: .regular, medium: .medium, semibold: .semibold, bold: .heavy),
                            labelCase: .uppercase, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 18, pillRadius: nil, rowRadius: 8, cardRadius: 12,
                              buttonRadius: 8, compactButtonRadius: 6, actionButtonRadius: 8, fieldRadius: 10,
                              dragChipRadius: 8, flightRadius: 6,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 1,
                              tickStroke: 1.5, tickStrokeStrong: 2, cardEdge: 1.25, dropEdge: 1.5, focusRing: 1.5, ringStroke: 2.5,
                              tick: .hexagon, groupHeader: .labelRuleCount),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 30, y: 14, alpha: 0.6), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.35)),
                                  panel: .init(wide: ShadowLayer(radius: 24, y: 10, alpha: 0.5), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.3)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 16, y: 8, alpha: 0.5), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.3)),
                                  pill: .init(wide: ShadowLayer(radius: 10, y: 4, alpha: 0.4), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.25)),
                                  dragChip: ShadowLayer(radius: 12, y: 5, alpha: 0.55),
                                  dragChipDark: ShadowLayer(radius: 12, y: 5, alpha: 0.6)),
            dress: ThemeDress(dateLabel: .tintedChip, projectMarker: .leadingBar, workingCard: .outlined,
                              subtaskConnector: .elbow, pillProgress: .ring),
            motion: .bouncy,
            glyphs: ThemeGlyphs(symbolScale: 1, capturePrompt: nil))

        t.type.tracking = .init(heading: 1, content: 0, chrome: 0.4)
        t.type.casesButtons = true
        t.layout = ThemeLayout(rowHeight: 38, cardHeight: 52, tickSize: 18, groupHeaderHeight: 30, gutter: 20, groupGap: 10, blockGap: 4)
        t.surface.edge = .gradientRim(width: 1.25, colors: [.same(hot.opacity(0.7)), .same(flame.opacity(0.45)), .same(deep.opacity(0.2))])

        t.structure = ThemeStructure(
            header: .banner(BannerHeader(fill: .same(banner), text: .same(rgb(255, 226, 168)))),
            rows: .rail(RailRows(color: .same(flame.opacity(0.5)), width: 2)),
            groups: .contained(ContainedGroups(fill: .same(slab), strip: .same(strip), outline: false, radius: 12)),
            captureAt: .bottom, captureForm: .field, dateLine: .trailing, tickSide: .leading,
            pill: .timerFirst)

        let lavaPort = SceneryRegion(x: 0.66, width: 0.32, points: 56, fromBottom: true)
        t.scenery = ThemeScenery(
            panel: [
                // The forge's mouth: coal at the top warming toward a red-brown foot.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(coal), 0), SceneryStop(.same(coal), 0.4),
                                                     SceneryStop(.same(rgb(48, 17, 10)), 1)], angle: 90)),
                // The hearth: a red glow at the foot that breathes. Moves.
                SceneryLayer(.pulse(.init(style: .glow, color: .same(rgb(220, 74, 20)), center: UnitPoint(x: 0.5, y: 1), radius: 0.8,
                                          period: 3.2, low: 0.18, high: 0.7, intensity: 1))),
                // The furnace port: molten metal bubbling behind the trailing end of the capture field's smoked glass, droplets merging and
                // parting. The band is the field's own height and its trailing third, past where the placeholder, the date preview's note
                // and its buttons end, so the only words ever over it are typed ones, on the field's dark glass. Moves.
                SceneryLayer(.lavaLamp(.init(count: 8, seed: 41, colors: [.same(rgb(226, 62, 14)), .same(rgb(255, 124, 30))],
                                             minRadius: 0.06, maxRadius: 0.09, speed: 0.17, travel: 0.2, softness: 6, intensity: 1)),
                             region: lavaPort, clearOfWords: true),
                // Their white-hot hearts: the same droplets drawn smaller. Moves.
                SceneryLayer(.lavaLamp(.init(count: 8, seed: 41, colors: [.same(hot), .same(rgb(255, 222, 140))],
                                             minRadius: 0.024, maxRadius: 0.038, speed: 0.17, travel: 0.2, softness: 4, intensity: 1)),
                             opacity: 0.85, region: lavaPort, clearOfWords: true),
                // Fine sparks rising fast. Moves.
                SceneryLayer(.particles(.init(style: .embers, count: 80, seed: 7, colors: [.same(flame), .same(hot)], speed: 62, direction: -94,
                                              drift: 12, minSize: 1.6, maxSize: 3.2, speedSpread: 0.7, intensity: 1.8))),
                // Big slow embers drifting up through the whole panel, flickering. Moves.
                SceneryLayer(.particles(.init(style: .embers, count: 16, seed: 23, colors: [.same(flame), .same(hot)], speed: 30, direction: -96,
                                              drift: 22, minSize: 3, maxSize: 4.4, speedSpread: 0.5, intensity: 1.6)),
                             opacity: 0.9),
            ],
            pill: [
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(coal), 0), SceneryStop(.same(rgb(44, 15, 9)), 1)], angle: 90)),
                // The pill breathes like a coal being blown on. Moves.
                SceneryLayer(.pulse(.init(style: .glow, color: .same(rgb(220, 74, 20)), center: UnitPoint(x: 0.5, y: 1), radius: 0.9,
                                          period: 2.6, low: 0.12, high: 0.75))),
                SceneryLayer(.particles(.init(style: .embers, count: 16, colors: [.same(flame), .same(hot)], speed: 22, direction: -90,
                                              drift: 8, minSize: 1.6, maxSize: 3, intensity: 1.7))),
            ],
            scrim: SceneryScrim(.same(coal), opacity: 0.25),
            extremes: [.same(coal), .same(rgb(180, 86, 48))])

        t.effects = ThemeEffects(
            glow: GlowStyle(radius: 9, opacity: 0.85, accents: true, heading: false, panelEdge: true, pillEdge: true, edgeColor: .same(flame)),
            // A hammer on hot metal: sparks fly off the tick along the row like a grinder's, then embers drop through the row. Kept in the
            // ticked row, so nothing lands on a neighbour's words.
            completion: CompletionEffect(kind: .fireworks, colors: [.same(whiteHot), .same(hot), .same(flame)], duration: 0.75, count: 36, scale: 1.3,
                                         origin: .tick, clip: .group, direction: 0, gravity: 70,
                                         then: .init(kind: .confetti(.circle), delay: 0.3, duration: 1.1,
                                                     colors: [.same(flame), .same(hot), .same(whiteHot)], count: 30, origin: .title),
                                         intensity: 1.5),
            motion: ThemeMotionStyle(.springy, hover: .glow, count: .roll),
            arrival: .iris,
            pill: PillLife(beat: 1))
        return t
    }()
}
