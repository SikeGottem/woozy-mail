// Blueprint: an architect's drafting sheet. Cyanotype blue with white linework by night, a whiteprint with blue linework by day; a title-block status bar, rows ruled into a schedule table, group names annotated in the sheet's margin, a bare prompt line, DIN lettering and diamond ticks. The graph paper drifts, a plotter light runs the border, and a ticked task is struck by a compass ring and stamped APPROVED.
import SwiftUI

extension Theme {
    static let blueprint: Theme = {
        var t = Theme(
            id: "blueprint",
            name: "Blueprint",
            appearance: .matchSystem,
            palette: ThemePalette(light: blueprintInk(dark: false, increaseContrast: false),
                                  dark: blueprintInk(dark: true, increaseContrast: false),
                                  lightContrast: blueprintInk(dark: false, increaseContrast: true),
                                  darkContrast: blueprintInk(dark: true, increaseContrast: true)),
            // Titles in the system face (the easiest thing to read); a drafter's lettering for everything else: DIN Condensed for the
            // sheet title, DIN Alternate (tabular, engineering numerals) for labels, dates and counts.
            type: ThemeType(heading: .named("DIN Condensed", fallback: .system),
                            content: .system,
                            chrome: .named("DIN Alternate", fallback: .monospaced),
                            sizes: .init(title: 26, body: 15, note: 14),
                            lineSpacing: .init(title: 0, body: 3, note: 2),
                            bodyLineStep: 22, firstLineHeight: 21,
                            // Medium drawn at semibold: the timer-first pill's small title holds its own beside the large reading. DIN has only its
                            // bold face, so the drafter's lettering is unchanged.
                            weights: .init(regular: .regular, medium: .semibold, semibold: .semibold, bold: .bold),
                            labelCase: .uppercase, digits: .alignedOnly),
            // Square-cornered everywhere: a drawing has no soft tiles. Only the sheet itself keeps a trimmed 4 pt corner. The sidebar draws
            // its own label, so the header style only chooses its number: `.numbered` gives every margin note a callout ("01").
            shape: ThemeShape(panelRadius: 4, pillRadius: 3, rowRadius: 1, cardRadius: 1,
                              buttonRadius: 1, compactButtonRadius: 1, actionButtonRadius: 1, fieldRadius: 1,
                              dragChipRadius: 1, flightRadius: 1,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 0.75,
                              tickStroke: 1.25, tickStrokeStrong: 1.75, cardEdge: 1, dropEdge: 1, focusRing: 1, ringStroke: 2,
                              tick: .diamond, groupHeader: .numbered, pillBarWidth: 66, pillBarHeight: 9),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 24, y: 12, alpha: 0.28), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.18)),
                                  panel: .init(wide: ShadowLayer(radius: 18, y: 10, alpha: 0.24), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.16)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 12, y: 7, alpha: 0.26), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.16)),
                                  pill: .init(wide: ShadowLayer(radius: 6, y: 3, alpha: 0.2), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.12)),
                                  dragChip: ShadowLayer(radius: 8, y: 3, alpha: 0.22),
                                  dragChipDark: ShadowLayer(radius: 8, y: 3, alpha: 0.5)),
            dress: ThemeDress(dateLabel: .plainText, projectMarker: .leadingBar, workingCard: .outlined,
                              subtaskConnector: .elbow, pillProgress: .pips),
            motion: .snappy,
            // The prompt line's mark: a drafter's crosshair where the next item will be drawn.
            glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: "+"))

        // Tracking only on the display heading. The chrome role also sets notes, hints and subtitles as running prose, and tracked
        // DIN slows a paragraph down, so it keeps the font's own spacing.
        t.type.tracking = .init(heading: 2.5, content: 0, chrome: 0)
        t.type.casesButtons = true
        t.shape.doneGlyph = .check
        // The sheet's border: a hairline drawn just inside the trimmed edge, as on every drawing.
        t.surface.edge = .doubleOutline(gap: 4, width: 0.75, color: .ink(\.rule))
        // A drafted rhythm: rows four grid squares tall, a small precise tick.
        t.layout = ThemeLayout(rowHeight: 32, cardHeight: 50, tickSize: 14, groupHeaderHeight: 30, gutter: 14, groupGap: 12, blockGap: 16)

        // The skeleton is the drawing sheet itself: the heading is the title block (one dense ruled cell), every row a cell of the
        // schedule table with the tick in its own column, group names written in the margin as sheet annotations, and new items
        // lettered straight onto the sheet after a crosshair rather than typed into a box. The pill leads with the running timer,
        // like a stopwatch reading on an instrument.
        t.structure = ThemeStructure(header: .statusBar(StatusBarHeader(fill: .ink(\.buttonFill))),
                                     rows: .boxed(BoxedRows(color: .ink(\.rim), lineWidth: 0.75, columnRule: true)),
                                     groups: .sidebar(SidebarGroups(width: 96, divider: true)),
                                     captureAt: .bottom, captureForm: .promptLine,
                                     dateLine: .trailing, tickSide: .leading, pill: .timerFirst)

        // Graph paper that drifts: a faint line every 8 pt and a firmer one every fifth (40 pt), both scrolling together (the two
        // patterns stay registered: their offsets differ by a whole number of minor squares), so the whole sheet slides slowly
        // under the words like paper feeding through a print machine.
        let minorGrid = SceneryLayer.Pattern(style: .grid, color: .fixed(light: rgb(40, 100, 190).opacity(0.10), dark: Color.white.opacity(0.075)),
                                             spacing: 8, lineWidth: 0.5, angle: 0, speed: 16)
        let majorGrid = SceneryLayer.Pattern(style: .grid, color: .fixed(light: rgb(40, 100, 190).opacity(0.26), dark: Color.white.opacity(0.18)),
                                             spacing: 40, lineWidth: 0.75, angle: 0, speed: 16)
        // The pill is only 44 pt tall: its grid is drawn stronger, or by day it reads as a plain white bar.
        let pillMinor = SceneryLayer.Pattern(style: .grid, color: .fixed(light: rgb(40, 100, 190).opacity(0.16), dark: Color.white.opacity(0.085)),
                                             spacing: 8, lineWidth: 0.5, angle: 0, speed: 8)
        let pillMajor = SceneryLayer.Pattern(style: .grid, color: .fixed(light: rgb(40, 100, 190).opacity(0.38), dark: Color.white.opacity(0.2)),
                                             spacing: 40, lineWidth: 0.75, angle: 0, speed: 8)
        let exposure = SceneryLayer(.linearGradient(stops: [SceneryStop(.fixed(light: rgb(252, 253, 255), dark: rgb(24, 66, 134)), 0),
                                                            SceneryStop(.fixed(light: rgb(244, 247, 252), dark: rgb(16, 52, 112)), 1)], angle: 120))
        // The plotter's pen light, running the sheet's inner border line: two cyan heads chasing round the drawing's frame, never
        // where words sit.
        let plotter = SceneryLayer.EdgeChase(colors: [.fixed(light: rgb(18, 84, 196), dark: rgb(150, 232, 255))], lights: 2, length: 0.09,
                                             speed: 0.12, width: 2, cornerRadius: 1, inset: 2.5, intensity: 1.6)
        // On the pill the head runs its trimmed edge, a lap every four seconds.
        let pillPlotter = SceneryLayer.EdgeChase(colors: [.fixed(light: rgb(18, 84, 196), dark: rgb(150, 232, 255))], lights: 1, length: 0.12,
                                                 speed: 0.25, width: 1.5, cornerRadius: 3, inset: 3, intensity: 1.4)
        // The plotter's carriage: a thin pen-line of light crossing the whole sheet every six seconds, leading to trailing, upright.
        // Off at time 0, so a still (Reduce Motion) never shows a stray line. Only 4 pt wide, so averaged over any 8 pt patch of words it never shifts the ground past the extremes below.
        let carriage = SceneryLayer.Sheen(color: .ink(\.accent), period: 6, sweep: 2.4, width: 0.01, angle: 0, intensity: 1.6, delay: 3)
        t.scenery = ThemeScenery(
            panel: [
                // Uneven exposure: the sheet a touch lighter top-leading, deeper bottom-trailing.
                exposure,
                SceneryLayer(.pattern(minorGrid)),
                SceneryLayer(.pattern(majorGrid)),
                SceneryLayer(.sheen(carriage)),
                SceneryLayer(.edgeChase(plotter), clearOfWords: true),
            ],
            pill: [
                SceneryLayer(.pattern(pillMinor)),
                SceneryLayer(.pattern(pillMajor)),
                SceneryLayer(.edgeChase(pillPlotter), clearOfWords: true),
            ],
            scrim: nil,
            extremes: [.fixed(light: rgb(252, 253, 255), dark: rgb(16, 52, 112)),
                       .fixed(light: rgb(226, 234, 246), dark: rgb(44, 88, 152))])
        // A compass ring struck from the tick and swept across its own row only (clipped to the row: inside a 32 pt cell it reads as
        // two arcs scanning across, never a blob over the neighbours or the margin notes), then the APPROVED stamp slammed down at a
        // small tilt in a deep cyan stamp-pad ink that is not the grid's blue: it slams from twice its size at 0.3 s, holds, and has
        // faded by 1.05 s. Drawn at its smallest (scale 0.7) because the stamp lands on the title's trailing end: the struck title's opening words stay readable.
        let stampInk = SceneryColor.fixed(light: rgb(0, 112, 168), dark: rgb(120, 236, 255))
        t.effects = ThemeEffects(
            glow: nil,
            completion: CompletionEffect(kind: .shockwave, colors: [.ink(\.accent), stampInk], duration: 0.55, scale: 0.7, reach: 150,
                                         clip: .row, direction: -5,
                                         then: .init(kind: .stamp, delay: 0.3, duration: 0.75, colors: [stampInk]),
                                         text: "APPROVED", intensity: 1.2),
            motion: ThemeMotionStyle(.mechanical, hover: .glow, count: .step),
            arrival: .wipe(degrees: 90),
            pill: PillLife(beat: 0.7))
        return t
    }()

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

    /// Night: white and pale-cyan linework on cyanotype blue. Day: navy ink and blue linework on a white print. Late is a pale coral
    /// by night (red reads poorly on blue), amber a warm yellow; green stays green. The one accent is the drafter's cyan.
    private static func blueprintInk(dark: Bool, increaseContrast ic: Bool) -> Ink {
        if dark {
            let accent = rgb(130, 224, 255)
            let line = Color(red: 0.86, green: 0.94, blue: 1)
            let dots: [Color] = [rgb(150, 200, 255), rgb(196, 176, 255), rgb(120, 220, 230), rgb(170, 180, 255),
                                 rgb(190, 205, 225), rgb(210, 190, 235), rgb(220, 170, 240), rgb(160, 215, 250)]
            return Ink(isDark: true, increaseContrast: ic,
                       primary: ic ? .white : rgb(246, 250, 255),
                       secondary: ic ? rgb(228, 240, 252) : rgb(184, 214, 240),
                       accent: accent,
                       amber: rgb(255, 214, 112),
                       red: rgb(255, 168, 160),
                       green: rgb(128, 236, 168),
                       surface: rgb(20, 58, 122),
                       rim: line.opacity(ic ? 0.85 : 0.6),
                       wash: line.opacity(0.11),
                       cursorFill: accent.opacity(0.1),
                       rule: line.opacity(ic ? 0.6 : 0.3),
                       // Opaque: a button is a title-block cell laid on the sheet, so a title it cuts ends under it, not through it.
                       buttonFill: ic ? rgb(46, 96, 170) : rgb(32, 78, 148),
                       onAccent: rgb(12, 40, 92),
                       dropFill: accent.opacity(0.2),
                       attentionFill: line.opacity(0.1),
                       ringTrack: line.opacity(ic ? 0.45 : 0.28),
                       shadow: rgb(2, 10, 30),
                       projectDots: dots)
        }
        let ink = rgb(16, 38, 84)
        let blue = rgb(40, 100, 190)
        let accent = rgb(18, 84, 196)
        let dots: [Color] = [rgb(0, 100, 210), rgb(120, 80, 200), rgb(0, 130, 150), rgb(70, 84, 190),
                             rgb(90, 105, 130), rgb(112, 100, 130), rgb(150, 70, 175), rgb(0, 120, 180)]
        return Ink(isDark: false, increaseContrast: ic,
                   primary: ic ? rgb(4, 16, 44) : ink,
                   // Navy-blue ink, not grey: it also draws the open tick diamonds (at half strength) and the pips' outlines.
                   secondary: ic ? rgb(16, 40, 96) : rgb(34, 70, 146),
                   accent: accent,
                   amber: rgb(150, 82, 0),
                   red: rgb(186, 32, 36),
                   green: rgb(18, 130, 66),
                   surface: rgb(250, 252, 255),
                   rim: blue.opacity(ic ? 0.9 : 0.65),
                   wash: blue.opacity(0.1),
                   cursorFill: accent.opacity(0.08),
                   rule: blue.opacity(ic ? 0.6 : 0.3),
                   buttonFill: ic ? rgb(200, 218, 246) : rgb(214, 228, 250),
                   onAccent: .white,
                   dropFill: accent.opacity(0.14),
                   attentionFill: blue.opacity(0.07),
                   ringTrack: ink.opacity(ic ? 0.6 : 0.45),
                   shadow: rgb(10, 24, 60),
                   projectDots: dots)
    }
}
