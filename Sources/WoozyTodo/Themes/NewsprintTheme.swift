// Newsprint: a broadsheet front page. A centred Didot masthead between heavy rules, items in ruled cells with italic bylines, section flags reversed out of solid ink, a classified-ad pointer and ruled blank at the foot; Charter titles on grainy off-white newsprint; a slow page shadow crossing, rows typed in, counts flipping, a FILED stamp. Dark is the night edition.
import SwiftUI

extension Theme {
    static let newsprint: Theme = {
        var t = Theme(
            id: "newsprint",
            name: "Newsprint",
            appearance: .matchSystem,
            palette: ThemePalette(light: newsprintInk(dark: false, increaseContrast: false),
                                  dark: newsprintInk(dark: true, increaseContrast: false),
                                  lightContrast: newsprintInk(dark: false, increaseContrast: true),
                                  darkContrast: newsprintInk(dark: true, increaseContrast: true)),
            // Didot for the masthead, Charter (cut for coarse printing) for every title, Times New Roman for the chrome: it has the narrow
            // and thin spaces dates and times are formatted with, which Charter lacks (its fallback space doubled every gap in the dateline).
            type: ThemeType(heading: .named("Didot", fallback: .serif),
                            content: .named("Charter", fallback: .serif),
                            chrome: .named("Times New Roman", fallback: .serif),
                            sizes: .init(title: 30, body: 15, note: 14),
                            lineSpacing: .init(title: 0, body: 2, note: 1),
                            bodyLineStep: 20, firstLineHeight: 19,
                            weights: .init(regular: .regular, medium: .regular, semibold: .bold, bold: .bold),
                            labelCase: .uppercase, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 0, pillRadius: 0, rowRadius: 0, cardRadius: 0,
                              buttonRadius: 0, compactButtonRadius: 0, actionButtonRadius: 0, fieldRadius: 0,
                              dragChipRadius: 0, flightRadius: 0,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 0.75,
                              tickStroke: 1.5, tickStrokeStrong: 2, cardEdge: 1, dropEdge: 1.5, focusRing: 1.5, ringStroke: 2,
                              // Section flags: the label reversed out of a solid ink block, then a rule and the count. Always labelled, so the first
                              // group under the masthead is a "TODAY" flag, never a bare rule.
                              tick: .square, groupHeader: .filledTab,
                              pillBarWidth: 44, pillBarHeight: 9, doneGlyph: .check),
            surface: SurfaceStyle(kind: .flat,
                                  // Flat paper casts nothing; only a dragged clipping lifts.
                                  keyPanel: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  panel: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  pill: .init(wide: ShadowLayer(radius: 0, y: 0, alpha: 0), tight: ShadowLayer(radius: 0, y: 0, alpha: 0)),
                                  dragChip: ShadowLayer(radius: 2, y: 1, alpha: 0.18),
                                  dragChipDark: ShadowLayer(radius: 2, y: 1, alpha: 0.5)),
            dress: ThemeDress(dateLabel: .italicText, projectMarker: .dot, workingCard: .outlined, // the item being worked boxed in a green rule, closed on every side
                              subtaskConnector: .elbow, pillProgress: .pips),
            motion: .snappy,
            glyphs: ThemeGlyphs(symbolScale: 0.92, capturePrompt: "\u{261E}"))

        t.type.tracking = .init(heading: 1.5, content: 0, chrome: 0)
        t.type.casesButtons = true
        // The box rule round a front-page item: a hairline outside and a heavy rule just inside it (thin-thick), on the panel and the pill.
        t.surface.edge = .doubleOutline(gap: 2.5, width: 1.75, color: .ink(\.rim))
        t.layout = ThemeLayout(rowHeight: 32, cardHeight: 46, tickSize: 14, groupHeaderHeight: 28, gutter: 14, groupGap: 6, blockGap: 10)

        // The front page's skeleton: a centred masthead between heavy rules with the dateline under it, every item a ruled cell of the
        // page's grid with its byline (the date) in italic under the headline, section flags, the Add a task line at the foot like a
        // classified coupon (a manicule in the tick column, a ruled blank under the words while typing), and the pill's progress in a tab set off at its leading end.
        t.structure = ThemeStructure(header: .masthead(MastheadHeader(titleScale: 1.45, ruleWidth: 2.5)),
                                     rows: .boxed(BoxedRows(color: .ink(\.rule), lineWidth: 0.75, columnRule: false)),
                                     groups: .inline,
                                     captureAt: .bottom, captureForm: .promptLine,
                                     dateLine: .underTitle, tickSide: .leading,
                                     pill: .tab(PillTab(fill: .ink(\.buttonFill))))

        let fibre = SceneryColor.fixed(light: Color(red: 0.36, green: 0.33, blue: 0.27), dark: Color(red: 0.45, green: 0.43, blue: 0.40))
        let screen = SceneryColor.fixed(light: Color(red: 0.07, green: 0.07, blue: 0.07), dark: Color(white: 0.92))
        // The light crossing the page: on day paper (already near white) a lamp shows as the soft shadow of the next leaf turning over it;
        // on the night edition as a faint warm lift. One band, same width and lean in both.
        let gloss = SceneryColor.fixed(light: Color(red: 0.30, green: 0.27, blue: 0.20), dark: Color(red: 0.70, green: 0.67, blue: 0.60))
        t.scenery = ThemeScenery(
            panel: [
                // Newsprint fibre all over: tiny specks that average out under words (warm grey and faint at night, so it reads as paper, not stars).
                SceneryLayer(.grain(.init(style: .speckle, density: 6, minSize: 0.4, maxSize: 1.1, colors: [fibre], seed: 17)), opacity: 0.22),
                // The halftone: a press-screen strip along the top edge, above the masthead, where no words ever sit; heaviest at the edge.
                SceneryLayer(.grain(.init(style: .halftone, density: 4, minSize: 2.2, maxSize: 0.2, colors: [screen])),
                             opacity: 0.35, region: .topBand(18), clearOfWords: true),
                // The only ambient motion: a soft band slowly crossing the page every eight seconds, as if a leaf were turned under a lamp.
                SceneryLayer(.sheen(.init(color: gloss, period: 8, sweep: 3.2, width: 0.5, angle: 18, intensity: 0.6))),
            ],
            pill: [
                SceneryLayer(.grain(.init(style: .speckle, density: 6, minSize: 0.4, maxSize: 1.1, colors: [fibre], seed: 5)), opacity: 0.22),
                // The same light crossing the pill, out of step with the panel's.
                SceneryLayer(.sheen(.init(color: gloss, period: 6, sweep: 1.8, width: 0.45, angle: 18, intensity: 0.7, delay: 3))),
            ],
            scrim: nil,
            extremes: [.ink(\.surface),
                       .fixed(light: Color(red: 0.80, green: 0.78, blue: 0.73), dark: Color(red: 0.26, green: 0.255, blue: 0.25)),
                       // A sheen's peak: the page shaded by the passing leaf (light, inside the fibre's darkest) or lifted toward grey (dark).
                       .fixed(light: Color(red: 0.98, green: 0.97, blue: 0.94), dark: Color(red: 0.24, green: 0.235, blue: 0.225))])
        t.effects = ThemeEffects(
            glow: nil,
            // The item is filed: a small rubber stamp thumped at the headline's end in ink, knocking off a few specks, and gone within the
            // second so the struck title reads again. Kept inside the item's own cell.
            completion: CompletionEffect(kind: .stamp, colors: [.ink(\.primary)], duration: 0.95, scale: 0.84, clip: .row, direction: -6,
                                         text: "FILED", intensity: 0.85),
            // Rows are typed in, set left to right; a headline is underlined when the pointer is on it; counts turn like a split-flap board.
            motion: ThemeMotionStyle(.typewriter, hover: .underline, count: .flip, stagger: 0.04),
            // The new page turns in.
            arrival: .flip,
            pill: PillLife(beat: 0.6))
        return t
    }()

    /// Off-white newsprint with black ink and one press red; the night edition is the same page printed white on black.
    private static func newsprintInk(dark: Bool, increaseContrast ic: Bool) -> Ink {
        func c(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
        }
        if dark {
            let paper = c(0x151413)
            let ink = ic ? c(0xFFFFFF) : c(0xEEEBE3)
            let secondary = ic ? c(0xDEDAD0) : c(0xB3AEA3)
            let amber = c(0xE8B04E)
            return Ink(isDark: true, increaseContrast: ic,
                       primary: ink, secondary: secondary,
                       accent: ic ? ink : c(0xA39E93), amber: amber, red: c(0xFF6F66), green: c(0x74C98A),
                       surface: paper,
                       rim: ink.opacity(ic ? 0.9 : 0.7),
                       wash: ink.opacity(0.06),
                       cursorFill: ink.opacity(0.10),
                       rule: ink.opacity(ic ? 0.75 : 0.5),
                       buttonFill: ink.opacity(ic ? 0.2 : 0.1),
                       onAccent: paper,
                       dropFill: ink.opacity(0.14),
                       attentionFill: amber.opacity(0.12),
                       ringTrack: secondary.opacity(0.35),
                       shadow: .black,
                       projectDots: [c(0x9DB4D6), c(0xB9B0D9), c(0x8CC3C9), c(0xC8C4BA), c(0x9AA6B8), c(0xC2A9CF)])
        }
        let paper = c(0xF2EFE6)
        let ink = ic ? c(0x000000) : c(0x121212)
        let secondary = ic ? c(0x2E2C28) : c(0x3F3C37)
        let amber = ic ? c(0x5E3C00) : c(0x7A4E00)
        return Ink(isDark: false, increaseContrast: ic,
                   primary: ink, secondary: secondary,
                   accent: ink, amber: amber, red: ic ? c(0x8E0A1C) : c(0xB00C22), green: ic ? c(0x15532A) : c(0x1E6633),
                   surface: paper,
                   rim: ink.opacity(ic ? 1 : 0.85),
                   wash: ink.opacity(0.035),
                   cursorFill: ink.opacity(0.08),
                   rule: ink.opacity(ic ? 0.8 : 0.6),
                   buttonFill: ink.opacity(ic ? 0.16 : 0.08),
                   onAccent: paper,
                   dropFill: ink.opacity(0.10),
                   attentionFill: amber.opacity(0.10),
                   ringTrack: secondary.opacity(0.3),
                   shadow: c(0x000000),
                   projectDots: [c(0x2F4A73), c(0x5A4A82), c(0x2E6A72), c(0x6B665C), c(0x3F4D63), c(0x6E4E7A)])
    }
}
