// Notebook: a ruled school exercise book. The day's date written large at the head of the page, a pencilled line to write a task on under it, plain rows on blue rules with the date pencilled under each title, pen circles in the right margin, window light and chalk dust drifting over the page, and a ticked title struck in ink and torn out.
import SwiftUI

extension Theme {
    static let notebook: Theme = {
        // The heading in a loose hand (Noteworthy). Task titles in Chalkboard SE, a schoolroom hand whose 1, I and l stay distinct
        // (Noteworthy's 1 reads as an I: "MKTG1100" became "MKTGIIOO"). The book's own labels, dates and buttons in plain print.
        let hand = FontFamily.named("Noteworthy-Bold", fallback: .rounded)
        let school = FontFamily.named("ChalkboardSE-Light", fallback: .rounded)
        let print = FontFamily.named("Avenir Next", fallback: .system)
        var t = Theme(
            id: "notebook",
            name: "Notebook",
            appearance: .matchSystem,
            palette: ThemePalette(light: notebookInk(dark: false, increaseContrast: false),
                                  dark: notebookInk(dark: true, increaseContrast: false),
                                  lightContrast: notebookInk(dark: false, increaseContrast: true),
                                  darkContrast: notebookInk(dark: true, increaseContrast: true)),
            type: ThemeType(heading: hand, content: school, chrome: print,
                            sizes: .init(title: 26, body: 16, note: 14),
                            lineSpacing: .init(title: 0, body: 2, note: 15),
                            // Chalkboard SE sets a little tall: 16 pt words on a 23 pt line. `firstLineHeight` 21 tucks the date line so a
                            // dated row grows by exactly one 17 pt ruling (19 pt line + 4 - 6 pt tuck): every task row is two or three rules.
                            bodyLineStep: 24, firstLineHeight: 21,
                            weights: .init(regular: .regular, medium: .regular, semibold: .bold, bold: .bold),
                            labelCase: .asTyped, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 8, pillRadius: 8, rowRadius: 4, cardRadius: 5,
                              buttonRadius: 5, compactButtonRadius: 5, actionButtonRadius: 6, fieldRadius: 6,
                              dragChipRadius: 4, flightRadius: 3,
                              hairline: 0.75, hairlineContrast: 1.25,
                              // No drawn rules of the app's own: the page's ruling is the only line. That also keeps the plain strike off a
                              // ticked title, so the ink stroke is its one mark, and leaves each header underlined by the page rule.
                              ruleWidth: 0.75,
                              tickStroke: 1.4, tickStrokeStrong: 1.9, cardEdge: 1.5, dropEdge: 1.5, focusRing: 1.5, ringStroke: 2,
                              // Numbered like the exercises in a school book ("01 Today", "02 Whenever"), and always labelled, so the
                              // first group under the hero is never a bare rule and a count. The page's ruling is the only line.
                              tick: .handDrawnCircle, groupHeader: .numbered,
                              pillBarWidth: 34, pillBarHeight: 7),
            // A sheet lying on a desk: a low, soft shadow, nothing glossy.
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 18, y: 8, alpha: 0.20), tight: ShadowLayer(radius: 1.5, y: 1, alpha: 0.10)),
                                  panel: .init(wide: ShadowLayer(radius: 14, y: 8, alpha: 0.16), tight: ShadowLayer(radius: 1.5, y: 1, alpha: 0.08)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 10, y: 6, alpha: 0.18), tight: ShadowLayer(radius: 1.5, y: 1, alpha: 0.08)),
                                  pill: .init(wide: ShadowLayer(radius: 5, y: 3, alpha: 0.14), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.06)),
                                  dragChip: ShadowLayer(radius: 6, y: 3, alpha: 0.16),
                                  dragChipDark: ShadowLayer(radius: 6, y: 3, alpha: 0.45)),
            dress: ThemeDress(dateLabel: .italicText, projectMarker: .leadingBar, workingCard: .washWithEdge,
                              subtaskConnector: .indentOnly, pillProgress: .pips),
            motion: .bouncy,
            glyphs: ThemeGlyphs(symbolScale: 1, capturePrompt: "\u{270E}"))

        // Chalkboard SE spaces its letters generously; a hair tighter wins back title room without crowding.
        t.type.tracking = .init(heading: 0, content: -0.4, chrome: 0)
        // Narrow ruling, 17 pt: a title fills one band and sits on its rule, a date pencilled under it fills the next. Every height is a
        // whole number of rules, so the rows stay on the lines down the page: a row is two rules, a dated row three, the working card
        // four (62 plus the app's 6 pt under it), a group header two with its gap (24 + 10).
        t.layout = ThemeLayout(rowHeight: 34, cardHeight: 62, tickSize: 18, groupHeaderHeight: 28, gutter: 28, groupGap: 6, blockGap: 0)

        // The skeleton of an exercise book: the date written big at the head of the page, the line to write on right under it, then
        // plain rows on the ruling with each date pencilled under its title, and the pen circles out in the right-hand margin.
        t.structure = ThemeStructure(header: .hero(HeroHeader(figure: .dayOfMonth, size: 64)),
                                     rows: .plain, groups: .inline,
                                     captureAt: .top, captureForm: .promptLine,
                                     dateLine: .underTitle, tickSide: .trailing, pill: .standard)

        let ruleLight = Color(red: 0.55, green: 0.70, blue: 0.90)
        let ruleDark = Color(red: 0.42, green: 0.54, blue: 0.70)
        let marginLight = Color(red: 0.90, green: 0.45, blue: 0.45)
        let marginDark = Color(red: 0.96, green: 0.50, blue: 0.52)
        let paperLight = Color(red: 0.988, green: 0.980, blue: 0.949)
        let paperDark = Color(red: 0.149, green: 0.188, blue: 0.239)
        // Window light by day, a warm desk lamp by night (the pill's sheen).
        let lightLight = Color(red: 1.0, green: 0.80, blue: 0.42)
        let lightDark = Color(red: 0.98, green: 0.82, blue: 0.52).opacity(0.36)
        // Cloud shadow passing over the desk by day; by night pale moonlight from the window drifting over the slate page.
        let cloud = SceneryColor.fixed(light: Color(red: 0.60, green: 0.66, blue: 0.78), dark: Color(red: 0.40, green: 0.47, blue: 0.60))
        // Pencil shavings: sharpened wood with a graphite edge, and a crumb of pink eraser.
        let wood = SceneryColor.fixed(light: Color(red: 0.80, green: 0.60, blue: 0.36), dark: Color(red: 0.62, green: 0.50, blue: 0.36))
        let graphite = SceneryColor.fixed(light: Color(red: 0.36, green: 0.38, blue: 0.44), dark: Color(red: 0.55, green: 0.58, blue: 0.64))
        let eraser = SceneryColor.fixed(light: Color(red: 0.93, green: 0.62, blue: 0.62), dark: Color(red: 0.70, green: 0.48, blue: 0.50))
        let blankPaper = SceneryLayer.Kind.linearGradient(stops: [SceneryStop(.ink(\.surface), 0), SceneryStop(.ink(\.surface), 1)], angle: 90)
        t.scenery = ThemeScenery(
            panel: [
                // Paper fibre: fine and faint, never a stain.
                SceneryLayer(.grain(.init(style: .speckle, density: 6, minSize: 0.4, maxSize: 0.9,
                                          colors: [.fixed(light: Color(red: 0.55, green: 0.45, blue: 0.30), dark: Color.white.opacity(0.45))], seed: 31)),
                             opacity: 0.14),
                // Narrow ruling on every title's baseline; the red margin runs through the project bars, which sit on it like a
                // coloured-pencil mark in the margin.
                SceneryLayer(.ruledLines(.init(color: .fixed(light: ruleLight, dark: ruleDark), lineWidth: 0.75, spacing: 17, offset: 13,
                                               margin: .fixed(light: marginLight, dark: marginDark), marginX: 11.5, marginWidth: 1)),
                             opacity: 0.7),
                // The page's blank head: the big date and the heading sit on plain paper.
                SceneryLayer(blankPaper, region: .topBand(118)),
                // Moving, slow: soft cloud shadow (by night moonlight) drifting across the page.
                SceneryLayer(.fog(.init(colors: [cloud], bands: 2, puffs: 5, seed: 11, speed: 16, centerY: 0.45, spread: 0.9,
                                        thickness: 0.34, intensity: 1)),
                             opacity: 0.45),
                // Moving, quick: shavings and eraser crumbs tumbling down the page.
                SceneryLayer(.particles(.init(style: .leaves, count: 18, seed: 7, colors: [wood, graphite, wood, eraser], speed: 30,
                                              direction: 100, drift: 16, minSize: 3.2, maxSize: 5, speedSpread: 0.5, intensity: 1.2)),
                             opacity: 0.9, parallax: 8),
            ],
            pill: [
                SceneryLayer(.ruledLines(.init(color: .fixed(light: ruleLight, dark: ruleDark), lineWidth: 0.75, spacing: 200, offset: 28,
                                               margin: .fixed(light: marginLight, dark: marginDark), marginX: 10, marginWidth: 1)),
                             opacity: 0.85),
                SceneryLayer(.sheen(.init(color: .fixed(light: lightLight, dark: lightDark), period: 5, sweep: 1.3, width: 0.35, angle: 18,
                                          intensity: 1.4, delay: 1.2))),
            ],
            scrim: nil,
            extremes: [.fixed(light: paperLight, dark: paperDark),
                       // The deepest cloud shadow by day (with a graphite shaving in it), the brightest moonlight by night.
                       .fixed(light: Color(red: 0.79, green: 0.80, blue: 0.83), dark: Color(red: 0.30, green: 0.335, blue: 0.395))])
        t.effects = ThemeEffects(
            glow: nil,
            // The title struck through in pen, drawn across over 0.4 s, then the line torn out of the page.
            completion: CompletionEffect(kind: .handStrike, colors: [.ink(\.accent)], duration: 0.75, count: 36, clip: .row, gravity: 34,
                                         then: .init(kind: .paperTear, delay: 0.42, duration: 0.95,
                                                     colors: [.ink(\.secondary), .fixed(light: ruleLight, dark: ruleDark)])),
            motion: ThemeMotionStyle(.springy, hover: .slide, count: .roll, intensity: 1),
            // A page turned over to today's.
            arrival: .flip,
            pill: PillLife(beat: 0.6))
        return t
    }()

    /// Off-white exercise-book paper with ballpoint-blue words and a red pen; at night a slate page with pale ink.
    private static func notebookInk(dark: Bool, increaseContrast ic: Bool) -> Ink {
        func c(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
        }
        let projectDots = Theme.classic.palette.roles(dark: dark, increaseContrast: false).projectDots
        if dark {
            let accent = c(0x9DBDFF)
            let amber = c(0xF2B661)
            let secondary = ic ? c(0xDCE3EE) : c(0xC6CEDA)
            return Ink(isDark: true, increaseContrast: ic,
                       primary: ic ? c(0xFFFFFF) : c(0xEEF2F8),
                       secondary: secondary,
                       accent: accent, amber: amber, red: c(0xFF968E), green: accent,
                       surface: c(0x26303D),
                       rim: c(0xEEF2F8).opacity(ic ? 0.6 : 0.16),
                       wash: c(ic ? 0x35414F : 0x2F3A48),
                       cursorFill: accent.opacity(0.16),
                       rule: c(0x9DBDFF).opacity(ic ? 0.55 : 0.30),
                       buttonFill: c(0xEEF2F8).opacity(ic ? 0.20 : 0.10),
                       onAccent: c(0x16202E),
                       dropFill: accent.opacity(0.20),
                       attentionFill: amber.opacity(0.10),
                       ringTrack: secondary.opacity(0.30),
                       shadow: .black,
                       projectDots: projectDots)
        }
        let ink = ic ? c(0x0E1A45) : c(0x1A2B66)
        let accent = ic ? c(0x14309A) : c(0x2246B0)
        let amber = ic ? c(0x6A3F00) : c(0x8A5300)
        let secondary = ic ? c(0x2E3446) : c(0x4D5468)
        return Ink(isDark: false, increaseContrast: ic,
                   primary: ink,
                   secondary: secondary,
                   accent: accent, amber: amber, red: ic ? c(0x9E1A12) : c(0xB3221A), green: accent,
                   surface: c(0xFCFAF2),
                   rim: c(0x1A2B66).opacity(ic ? 0.6 : 0.18),
                   wash: c(ic ? 0xE6EBF5 : 0xEDF1F8),
                   cursorFill: accent.opacity(0.09),
                   rule: accent.opacity(ic ? 0.55 : 0.32),
                   buttonFill: accent.opacity(ic ? 0.16 : 0.08),
                   onAccent: c(0xFCFAF2),
                   dropFill: accent.opacity(0.12),
                   attentionFill: amber.opacity(0.09),
                   ringTrack: secondary.opacity(0.26),
                   shadow: Color(red: 0.15, green: 0.18, blue: 0.30),
                   projectDots: projectDots)
    }
}
