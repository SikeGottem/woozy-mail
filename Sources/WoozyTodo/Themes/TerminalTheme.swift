// Terminal: a shell session. Menlo on near-black with a phosphor-green accent, a tmux-style status bar, a `$` prompt you type at the top with the output below, group labels in a numbered sidebar column, `[ ]` ticks and `└` subtasks; faint glyph rain, a flickering tube with the odd glitch bar, rows typed in, a neon tube that shorts out round a ticked title.
import SwiftUI

extension Theme {
    static let terminal: Theme = {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        let phosphor = rgb(74, 246, 120)
        // The status bar: a solid deep-green strip, like tmux's, that primary and secondary both read on.
        let bar = rgb(14, 40, 22)

        var t = Theme(
            id: "terminal",
            name: "Terminal",
            appearance: .alwaysDark,
            palette: ThemePalette(light: terminalInk(increaseContrast: false),
                                  dark: terminalInk(increaseContrast: false),
                                  lightContrast: terminalInk(increaseContrast: true),
                                  darkContrast: terminalInk(increaseContrast: true)),
            type: ThemeType(heading: .named("Menlo", fallback: .monospaced),
                            content: .named("Menlo", fallback: .monospaced),
                            chrome: .named("Menlo", fallback: .monospaced),
                            sizes: .init(title: 17, body: 13, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 2),
                            bodyLineStep: 19, firstLineHeight: 16,
                            weights: .init(regular: .regular, medium: .regular, semibold: .bold, bold: .bold),
                            labelCase: .lowercase, digits: .tabularEverywhere),
            shape: ThemeShape(panelRadius: 6, pillRadius: 6, rowRadius: 4, cardRadius: 3,
                              buttonRadius: 2, compactButtonRadius: 2, actionButtonRadius: 3, fieldRadius: 3,
                              dragChipRadius: 3, flightRadius: 2,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 1,
                              tickStroke: 1.25, tickStrokeStrong: 1.5, cardEdge: 1, dropEdge: 1, focusRing: 1.5, ringStroke: 2.5,
                              tick: .brackets, groupHeader: .numbered, pillBarWidth: 40, pillBarHeight: 8),
            surface: SurfaceStyle(kind: .flat,
                                  keyPanel: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  panel: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  pill: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  dragChip: ShadowLayer(radius: 0, y: 0, alpha: 0),
                                  dragChipDark: ShadowLayer(radius: 0, y: 0, alpha: 0)),
            dress: ThemeDress(dateLabel: .italicText, projectMarker: .leadingBar, workingCard: .outlined,
                              subtaskConnector: .elbow, pillProgress: .segmentedBar),
            motion: .snappy,
            glyphs: ThemeGlyphs(symbolScale: 0.9, capturePrompt: "$"))

        // A hair tight, like a terminal's cell grid: a sidebar label like "waiting on" holds one line, the status bar wraps later,
        // and 13 pt titles show more of themselves in the narrower rows.
        t.type.tracking = .init(heading: 0, content: -0.3, chrome: -0.4)
        // Dense, like a scrollback: short rows, tight gaps, a narrow gutter.
        t.layout = ThemeLayout(rowHeight: 30, cardHeight: 44, tickSize: 14, groupHeaderHeight: 26, gutter: 16, groupGap: 8, blockGap: 10)
        // A bezel: the screen set a little into its case.
        t.surface.edge = .innerBevel(depth: 2, light: .same(phosphor.opacity(0.22)), dark: .same(.black.opacity(0.6)))

        // The skeleton: a status bar on top, the prompt directly under it with the output below, group labels down a numbered
        // sidebar, dates on a second line so monospaced titles keep their room, and a pill that leads with the running clock.
        t.structure = ThemeStructure(header: .statusBar(StatusBarHeader(fill: .same(bar))),
                                     rows: .plain,
                                     groups: .sidebar(SidebarGroups(width: 112, divider: true)),
                                     captureAt: .top, captureForm: .promptLine,
                                     dateLine: .underTitle, tickSide: .leading, pill: .timerFirst)

        // The tube: fixed scanlines, then (moving) glyph rain, and the screen's own flicker with a glitch bar now and then.
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.scanlines(.init(spacing: 3, lineWidth: 1, color: .same(.black), vignette: 0.45, roll: 0)), opacity: 0.45),
                SceneryLayer(.pulse(.init(style: .vignette, color: .same(.black), period: 4.5, low: 0.15, high: 0.55))),
                SceneryLayer(.scanlines(.init(spacing: 3, lineWidth: 1, color: .same(.black), vignette: 0, roll: 45)), opacity: 0.5),
                // Glyph rain: long dim tails under a bright head, enough columns and speed to read as falling between frames.
                SceneryLayer(.particles(.init(style: .glyphs, count: 24, seed: 23,
                                              colors: [.same(rgb(20, 70, 36)), .same(rgb(40, 130, 70)), .same(rgb(90, 190, 120))],
                                              speed: 95, direction: 90, drift: 0, minSize: 10, maxSize: 12, speedSpread: 0.6, intensity: 1)),
                             opacity: 0.8),
                // The tube's flicker on its own, strong; then the glitch bars on their own, more often, quiet enough to sit under words.
                SceneryLayer(.crt(.init(flicker: 1, glitchEvery: 0, veil: .same(phosphor), seed: 41, intensity: 1.6))),
                SceneryLayer(.crt(.init(flicker: 0, glitchEvery: 2.5, glitchLength: 0.22,
                                        colors: [.same(phosphor), .same(rgb(90, 220, 255))], seed: 43, intensity: 0.26))),
            ],
            pill: [
                SceneryLayer(.scanlines(.init(spacing: 3, lineWidth: 1, color: .same(.black), vignette: 0.3)), opacity: 0.4),
                SceneryLayer(.crt(.init(flicker: 1, glitchEvery: 0, veil: .same(phosphor), seed: 7, intensity: 1.4))),
                SceneryLayer(.crt(.init(flicker: 0, glitchEvery: 6, glitchLength: 0.15,
                                        colors: [.same(phosphor), .same(rgb(90, 220, 255))], seed: 9, intensity: 0.22))),
            ],
            scrim: nil,
            // The darkest is a vignetted corner; the lightest a glyph head passing through a flicker's peak (measured over 8 pt
            // squares, every 0.15 s for 9 s, glitch bars included).
            extremes: [.same(.black), .same(rgb(54, 92, 64))])

        t.effects = ThemeEffects(
            glow: GlowStyle(radius: 5, opacity: 0.6, accents: true, heading: true, panelEdge: true, pillEdge: true, edgeColor: .same(Color(red: 74 / 255, green: 246 / 255, blue: 120 / 255).opacity(0.5))),
            // The tube round the title lights and stutters, then the whole row breaks into big phosphor shards, all inside the row.
            completion: CompletionEffect(kind: .neonFlicker, colors: [.same(phosphor)], duration: 0.75, scale: 1.4, origin: .title,
                                         clip: .row, gravity: 18,
                                         then: .init(kind: .shatter, delay: 0.5, duration: 0.85,
                                                     colors: [.same(phosphor), .same(rgb(150, 255, 180)), .same(rgb(40, 160, 80))],
                                                     origin: .row),
                                         intensity: 1.5),
            motion: ThemeMotionStyle(.typewriter, hover: .sweep, count: .scramble, stagger: 0.03),
            arrival: .wipe(degrees: 90),
            pill: PillLife(beat: 0.7))
        return t
    }()

    /// Phosphor green on near-black. Late is a soft red, today an amber, both lifted to hold 4.5:1 on the dark ground.
    private static func terminalInk(increaseContrast ic: Bool) -> Ink {
        let phosphor = Color(red: 74 / 255, green: 246 / 255, blue: 120 / 255)
        let text = Color(red: 205 / 255, green: 248 / 255, blue: 212 / 255)
        let secondary = Color(red: 172 / 255, green: 220 / 255, blue: 182 / 255)
        let amber = Color(red: 1, green: 200 / 255, blue: 80 / 255)
        // Muted slate tones: projects stay distinguishable without a loud cyan or violet against the phosphor.
        let dots: [(Double, Double, Double)] = [(120, 150, 190), (150, 140, 185), (110, 160, 170), (135, 140, 175),
                                                (150, 160, 170), (165, 155, 180), (170, 140, 175), (125, 160, 185)]
        return Ink(isDark: true, increaseContrast: ic,
                   primary: ic ? .white : text,
                   secondary: ic ? Color(red: 190 / 255, green: 235 / 255, blue: 200 / 255) : secondary,
                   accent: phosphor,
                   amber: amber,
                   red: Color(red: 1, green: 160 / 255, blue: 150 / 255),
                   green: phosphor,
                   surface: Color(red: 8 / 255, green: 12 / 255, blue: 9 / 255),
                   rim: phosphor.opacity(ic ? 0.7 : 0.35),
                   wash: phosphor.opacity(0.07),
                   cursorFill: phosphor.opacity(0.2),
                   rule: phosphor.opacity(ic ? 0.6 : 0.3),
                   buttonFill: phosphor.opacity(ic ? 0.25 : 0.14),
                   onAccent: .black,
                   dropFill: phosphor.opacity(0.2),
                   attentionFill: amber.opacity(0.1),
                   ringTrack: secondary.opacity(0.3),
                   shadow: .black,
                   projectDots: dots.map { Color(red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255) })
    }
}
