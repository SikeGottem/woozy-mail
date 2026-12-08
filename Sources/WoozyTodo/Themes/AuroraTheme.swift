// Aurora: an always-dark polar sky. A curtain of green auroral rays hangs from the top edge over a bright, drifting hem and fades to near-black behind the list; thin lowercase sans, icy-cyan ticks, a green-to-violet rim, a ripple when a task is ticked.
import SwiftUI

extension Theme {
    static let aurora: Theme = {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        // The night: near-black with a blue cast; the sky right under the lights carries a trace of green.
        let night = rgb(5, 8, 17)
        let sky = rgb(6, 18, 24)
        // The lights. Green carries the idea (it's the colour of a real aurora), teal is second, violet only a trace in one corner.
        // Only the scenery uses this green: in the rows green still means done and live, and nothing else.
        let ray = rgb(70, 236, 150)
        let hem = rgb(120, 255, 180)
        let lightTeal = rgb(30, 170, 190)
        let lightViolet = rgb(130, 80, 230)
        let ice = rgb(150, 232, 246)

        func ink(_ ic: Bool) -> Ink {
            // An icy grey-blue: quiet next to the titles, so the date column stays a column and not a second voice. It is also the
            // ticks' ring (at half strength), so every open tick reads cold and blue rather than grey.
            let secondary = ic ? rgb(220, 236, 244) : rgb(176, 212, 224)
            return Ink(isDark: true, increaseContrast: ic,
                       primary: ic ? .white : rgb(238, 244, 250),
                       secondary: secondary,
                       accent: ice,
                       amber: rgb(255, 204, 110),
                       red: rgb(255, 146, 158),
                       green: rgb(118, 238, 158),
                       surface: night,
                       rim: ice.opacity(ic ? 0.85 : 0.14),
                       // The add-task field and a hovered row: barely there, so the footer is glass-thin, not a grey slab.
                       wash: rgb(170, 220, 255).opacity(ic ? 0.08 : 0.035),
                       cursorFill: ice.opacity(0.12),
                       // Almost invisible: the only full-width rule is the one under the heading's own group, and it should read as
                       // a faint horizon the count sits on, not a stray line.
                       rule: rgb(150, 220, 230).opacity(ic ? 0.6 : 0.08),
                       buttonFill: rgb(200, 230, 255).opacity(ic ? 0.22 : 0.07),
                       onAccent: night,
                       dropFill: ice.opacity(0.16),
                       attentionFill: ice.opacity(0.07),
                       ringTrack: rgb(170, 200, 230).opacity(ic ? 0.4 : 0.16),
                       shadow: .black,
                       projectDots: [rgb(120, 170, 255), rgb(170, 140, 255), rgb(90, 200, 220), rgb(146, 156, 255),
                                     rgb(150, 168, 190), rgb(186, 170, 220), rgb(110, 210, 240), rgb(200, 150, 240)])
        }

        var t = Theme(
            id: "aurora",
            name: "Aurora",
            appearance: .alwaysDark,
            palette: ThemePalette(light: ink(false), dark: ink(false), lightContrast: ink(true), darkContrast: ink(true)),
            type: ThemeType(heading: .named("HelveticaNeue-Thin", fallback: .system),
                            content: .system,
                            chrome: .system,
                            sizes: .init(title: 28, body: 16, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 2),
                            bodyLineStep: 22, firstLineHeight: 21,
                            // Two steps lighter: nothing on the page or the pill is heavier than regular except a rare bold.
                            weights: .init(regular: .regular, medium: .regular, semibold: .regular, bold: .medium),
                            labelCase: .lowercase, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 24, pillRadius: nil, rowRadius: 10, cardRadius: 14,
                              buttonRadius: 9, compactButtonRadius: 7, actionButtonRadius: 10, fieldRadius: 12,
                              dragChipRadius: 10, flightRadius: 6,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 0.75,
                              tickStroke: 1.25, tickStrokeStrong: 1.5, cardEdge: 1, dropEdge: 1.5, focusRing: 1.5, ringStroke: 2,
                              tick: .circle, groupHeader: .plainLabel),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 32, y: 16, alpha: 0.55), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.3)),
                                  panel: .init(wide: ShadowLayer(radius: 26, y: 12, alpha: 0.45), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.25)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 16, y: 8, alpha: 0.45), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.25)),
                                  pill: .init(wide: ShadowLayer(radius: 10, y: 4, alpha: 0.35), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.2)),
                                  dragChip: ShadowLayer(radius: 12, y: 5, alpha: 0.5),
                                  dragChipDark: ShadowLayer(radius: 12, y: 5, alpha: 0.55)),
            dress: ThemeDress(dateLabel: .plainText, projectMarker: .dot, workingCard: .outlined,
                              subtaskConnector: .guideLine, pillProgress: .ring),
            motion: .calm,
            glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: nil))

        t.type.tracking = .init(heading: 1.5, content: 0, chrome: 0.5)
        t.type.headingGradient = HeadingGradient(from: .same(rgb(176, 248, 222)), to: .same(rgb(214, 204, 255)))
        t.type.casesButtons = true
        t.layout = ThemeLayout(rowHeight: 36, cardHeight: 52, tickSize: 16, groupHeaderHeight: 26, gutter: 22, groupGap: 14, blockGap: 24)
        t.surface.edge = .gradientRim(width: 1.25, colors: [.same(ray.opacity(0.8)), .same(lightTeal.opacity(0.5)),
                                                             .same(lightViolet.opacity(0.45)), .same(lightViolet.opacity(0.1))])

        // The curtain's rays: many thin vertical lines across the width, each its own strength, seeded so every render is the same.
        // A fold of brightness runs along the curtain (dim behind the heading's word on the left, strongest right of the subtitle),
        // so it reads as one hanging sheet of light, not a barcode.
        func rays(count: Int, seed: UInt64, strength: Double, fold: (Double) -> Double) -> [SceneryStop] {
            var state = seed
            func unit() -> Double {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Double((state >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
            }
            var stops = [SceneryStop(.same(ray.opacity(0)), 0)]
            var x = 0.004
            for _ in 0..<count {
                x += 0.6 / Double(count) + unit() * 1.4 / Double(count)
                guard x < 0.992 else { break }
                let half = 0.0025 + unit() * 0.0045
                let alpha = strength * fold(x) * (0.35 + 0.65 * unit())
                stops.append(SceneryStop(.same(ray.opacity(0)), max(0, x - half)))
                stops.append(SceneryStop(.same(ray.opacity(alpha)), x))
                stops.append(SceneryStop(.same(ray.opacity(0)), min(1, x + half)))
            }
            stops.append(SceneryStop(.same(ray.opacity(0)), 1))
            return stops
        }
        let curtainFold: (Double) -> Double = { x in
            // Low under "today" (x < 0.3), rising through the middle, brightest from 0.6 to 0.95, a second, weaker fold on the far left.
            let main = exp(-pow((x - 0.78) / 0.2, 2))
            let left = 0.22 * exp(-pow((x - 0.04) / 0.08, 2))
            return min(1, 0.1 + main + left)
        }
        // The hero heading is taller than the compact line, so the curtain hangs deeper: its hem still runs in the gap between the
        // next-up line and the first card, where no words sit.
        let curtainDepth: CGFloat = 130
        let hemBand: CGFloat = 138

        t.scenery = ThemeScenery(
            panel: [
                // The sky under the lights: a trace of green-black at the top, falling to the night behind the list.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(sky), 0), SceneryStop(.same(night), 0.6), SceneryStop(.same(night), 1)],
                                             angle: 90), region: .topBand(200)),
                // The curtain: rays hanging from the top, leaning a few degrees like the real thing.
                SceneryLayer(.linearGradient(stops: rays(count: 95, seed: 17, strength: 1, fold: curtainFold), angle: 4),
                             opacity: 0.5, region: .topBand(curtainDepth), blend: .screen),
                SceneryLayer(.linearGradient(stops: rays(count: 60, seed: 41, strength: 0.7, fold: curtainFold), angle: -3),
                             opacity: 0.32, region: .topBand(curtainDepth), blend: .screen),
                // The rays fade upward into the dark: their light is at the hem, as an aurora's is.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(night.opacity(0.9)), 0), SceneryStop(.same(night.opacity(0.45)), 0.35),
                                                     SceneryStop(.same(night.opacity(0)), 0.74), SceneryStop(.same(night.opacity(0.0)), 0.8),
                                                     SceneryStop(.same(night), 0.95), SceneryStop(.same(night), 1)],
                                             angle: 90), region: .topBand(curtainDepth + 4)),
                // A trace of violet in the top-right corner only, at half its old strength.
                SceneryLayer(.radialGradient(stops: [SceneryStop(.same(lightViolet.opacity(0.55)), 0), SceneryStop(.same(lightViolet.opacity(0)), 1)],
                                             center: UnitPoint(x: 1, y: 0), radius: 0.35),
                             opacity: 0.28, region: .topBand(160), blend: .screen),
                // The curtain's body: a soft green sheet just above the hem, under the rays' lower ends. Moves.
                SceneryLayer(.aurora(.init(colors: [.same(ray)],
                                           centerY: 0.72, amplitude: 0.12, thickness: 0.36, blur: 10, speed: 0.075)),
                             opacity: 0.22, region: .topBand(curtainDepth), blend: .screen),
                // A slow teal swell behind the rays, the second colour of the sky. Moves.
                SceneryLayer(.aurora(.init(colors: [.same(lightTeal)],
                                           centerY: 0.5, amplitude: 0.22, thickness: 0.5, blur: 14, speed: 0.06)),
                             opacity: 0.18, region: .topBand(curtainDepth), blend: .screen),
                // The curtain breathes: every five seconds its outer reaches dim into the night and come back, so the rays seem to
                // swell and fade. Darkening only, so it never costs the words contrast.
                SceneryLayer(.pulse(.init(style: .vignette, color: .same(night), period: 5, low: 0, high: 0.55)),
                             region: .topBand(curtainDepth)),
                // The hem: the bright lower edge of the curtain, rippling slowly in the gap between the subtitle and the first row,
                // where no words sit. Thin and lightly blurred so it ends well inside its band.
                SceneryLayer(.aurora(.init(colors: [.same(hem)],
                                           centerY: 0.87, amplitude: 0.055, thickness: 0.1, blur: 3, speed: 0.075)),
                             opacity: 0.75, region: .topBand(hemBand), blend: .screen,
                             clearOfWords: true),
            ],
            pill: [
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(sky), 0), SceneryStop(.same(night), 0.7)], angle: 90)),
                // Thin diagonal ribbons of green and teal across the capsule's upper half, darker behind the words.
                SceneryLayer(.linearGradient(stops: rays(count: 26, seed: 5, strength: 1, fold: { x in 0.25 + 0.75 * exp(-pow((x - 0.7) / 0.3, 2)) }),
                                             angle: 20),
                             opacity: 0.75, region: .top(0.5), blend: .screen),
                SceneryLayer(.aurora(.init(colors: [.same(ray), .same(lightTeal)],
                                           centerY: 0.12, amplitude: 0.18, thickness: 0.32, blur: 5, speed: 0.05)),
                             opacity: 0.55, blend: .screen),
            ],
            scrim: nil,
            extremes: [.same(night), .same(rgb(28, 86, 72))])
        t.effects = ThemeEffects(glow: GlowStyle(radius: 4, opacity: 0.85, accents: true, heading: true, panelEdge: false, pillEdge: true,
                                                 edgeColor: .same(lightTeal)),
                                 // A swell of aurora light across the ticked row's card, then mint and ice rings opening from the tick
                                 // along it. Both are clipped to the row, so the light stays on its own card and never crosses a
                                 // neighbour's words. (The step 6 wave was tried here: its band fill doesn't draw, which leaves only its
                                 // crest, a hairline running across other rows' titles.)
                                 completion: CompletionEffect(kind: .glowPulse, colors: [.same(hem)],
                                                              duration: 0.85, scale: 2.2, origin: .title, clip: .row,
                                                              then: .init(kind: .ripple, delay: 0.1, duration: 0.8,
                                                                          colors: [.same(rgb(150, 246, 214)), .same(ice)], origin: .tick),
                                                              intensity: 1.5),
                                 // Rows rise out of a soft blur; a hovered row glows; counts fade from one number to the next.
                                 motion: ThemeMotionStyle(.calm, hover: .glow, count: .fade),
                                 // Arrives with the plain crossfade: the sky fading in is already the right gesture for a night sky.
                                 arrival: .crossfade,
                                 // The working dot beats with the live timer, in the live green.
                                 pill: PillLife(beat: 0.7))

        // The skeleton, lightly: the day's open count as a big thin figure under the curtain, and each row on a pane of smoked glass.
        // The pane is a mid blue-grey at half strength, so it lifts the night a little (it reads as a pane) but pulls any green
        // light under it down, keeping the date column's grey at 4.5:1 over the curtain's brightest green.
        t.structure.header = .hero(HeroHeader(figure: .remaining, size: 52))
        t.structure.rows = .cards(CardRows(gap: 5, fill: .same(rgb(20, 29, 40).opacity(0.5)), radius: 12, outline: false))
        t.family = .spotlight
        return t
    }()
}
