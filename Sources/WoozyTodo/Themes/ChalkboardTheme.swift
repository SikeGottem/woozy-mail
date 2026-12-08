// Chalkboard: an always-dark classroom slate in a bevelled wooden frame, with coloured paper notes pinned on it. A huge chalk count of what's left, a Chalkduster heading over Chalkboard SE words, chalk dust drifting down toward the ledge, rows that bounce in, and a chalk strike then a fall of dust when a task is done.
import SwiftUI

extension Theme {
    static let chalkboard: Theme = {
        let ink = chalkboardInk(increaseContrast: false)
        var t = Theme(
            id: "chalkboard",
            name: "Chalkboard",
            appearance: .alwaysDark,
            palette: ThemePalette(light: ink, dark: ink,
                                  lightContrast: chalkboardInk(increaseContrast: true),
                                  darkContrast: chalkboardInk(increaseContrast: true)),
            // Chalkduster for the heading (the big count is chalk on the board); everything he reads is Chalkboard SE, the steadier
            // chalk hand. Every weight draws regular: Chalkduster has one face, and a synthetic bold smudges its 5 into an S;
            // Chalkboard SE Bold reads like a sign.
            type: ThemeType(heading: .named("Chalkduster", fallback: .rounded),
                            content: .named("Chalkboard SE", fallback: .rounded),
                            chrome: .named("Chalkboard SE", fallback: .rounded),
                            sizes: .init(title: 24, body: 15, note: 15),
                            lineSpacing: .init(title: 2, body: 3, note: 2),
                            bodyLineStep: 22, firstLineHeight: 21,
                            weights: .init(regular: .regular, medium: .regular, semibold: .regular, bold: .regular),
                            labelCase: .lowercase, digits: .alignedOnly),
            // Notes have small, paper-like corners (the note's corner is min(4, rowRadius)).
            shape: ThemeShape(panelRadius: 9, pillRadius: 12, rowRadius: 3, cardRadius: 6,
                              buttonRadius: 6, compactButtonRadius: 5, actionButtonRadius: 7, fieldRadius: 6,
                              dragChipRadius: 4, flightRadius: 3,
                              hairline: 1.5, hairlineContrast: 2, ruleWidth: 1.5,
                              tickStroke: 1.8, tickStrokeStrong: 2.2, cardEdge: 1.5, dropEdge: 1.5, focusRing: 1.5, ringStroke: 2.5,
                              tick: .handDrawnCircle, groupHeader: .asciiRule),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 26, y: 12, alpha: 0.45), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.3)),
                                  panel: .init(wide: ShadowLayer(radius: 22, y: 10, alpha: 0.38), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.26)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 14, y: 7, alpha: 0.4), tight: ShadowLayer(radius: 2, y: 1, alpha: 0.24)),
                                  pill: .init(wide: ShadowLayer(radius: 8, y: 4, alpha: 0.3), tight: ShadowLayer(radius: 1, y: 1, alpha: 0.22)),
                                  dragChip: ShadowLayer(radius: 10, y: 4, alpha: 0.5),
                                  dragChipDark: ShadowLayer(radius: 10, y: 4, alpha: 0.5)),
            // Dates are little coloured chalk-crayon tags stuck on the note, so late and today read on any paper colour.
            dress: ThemeDress(dateLabel: .filledChip, projectMarker: .dot, workingCard: .outlined,
                              subtaskConnector: .guideLine, pillProgress: .pips),
            motion: .bouncy,
            glyphs: ThemeGlyphs(symbolScale: 1, capturePrompt: nil))

        t.type.tracking = .init(heading: 1, content: -0.2, chrome: 0.2)
        t.shape.doneGlyph = .check
        // The pill's day is a row of little chalk rings inside the board, clear of the wooden frame.
        t.shape.pillBarWidth = 40
        t.shape.pillBarHeight = 8
        // The wooden frame: a 7 pt moulding, lit top-left and shaded bottom-right. Semi-opaque, so the oak grain and the groove drawn
        // under it (the frame layers below) show through; over the plain board (Increase Contrast) it still reads as a brown frame.
        t.surface.edge = .innerBevel(depth: frame, light: .same(rgb(226, 178, 122).opacity(0.62)), dark: .same(rgb(52, 31, 15).opacity(0.7)))
        t.layout = ThemeLayout(rowHeight: 38, cardHeight: 54, tickSize: 18, groupHeaderHeight: 30, gutter: 24, groupGap: 14, blockGap: 12)

        // The skeleton: a classroom board with paper pinned on it. A huge chalk count of what's left, the Add a task field right under
        // it, every row on its own tilted note of coloured sugar paper, groups as chalk labels written on the board between them.
        t.structure = ThemeStructure(header: .hero(HeroHeader(figure: .remaining, size: 66)),
                                     rows: .notes(NoteRows(colors: notePapers, rotation: 0.8, gap: 12)),
                                     groups: .inline, captureAt: .top, captureForm: .field,
                                     dateLine: .trailing, tickSide: .leading, pill: .standard)

        let board = rgb(33, 53, 45)
        let boardLight = rgb(44, 66, 57)
        let chalk = rgb(236, 236, 226)
        t.scenery = ThemeScenery(
            panel: [
                // The slate itself: a touch lighter at the top where the window light falls.
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(boardLight), 0), SceneryStop(.same(board), 0.5),
                                                     SceneryStop(.same(rgb(30, 49, 41)), 1)], angle: 96)),
                // The frame's oak under the bevel: streaked along each rail, with a dark groove where wood meets slate.
                rail(.topBand(frame + 1.5), angle: 90, grooveAtEnd: true),
                rail(.bottomBand(frame + 1.5), angle: 90, grooveAtEnd: false),
                rail(SceneryRegion(x: 0, y: 0, width: (frame + 1.5) / 400, height: 1), angle: 0, grooveAtEnd: true),
                rail(SceneryRegion(x: 1 - (frame + 1.5) / 400, y: 0, width: (frame + 1.5) / 400, height: 1), angle: 0, grooveAtEnd: false),
                // Dust settled toward the ledge, and old smudges everywhere.
                SceneryLayer(.grain(.init(style: .dust, density: 1.4, minSize: 0.6, maxSize: 1.8, colors: [.same(chalk), .same(rgb(196, 210, 200))], seed: 31)),
                             opacity: 0.34, region: .bottom(0.33)),
                SceneryLayer(.grain(.init(style: .speckle, density: 1.6, minSize: 0.3, maxSize: 0.8, colors: [.same(chalk)], seed: 5)),
                             opacity: 0.12),
                // Moving from here up. The slow layer: half-wiped eraser swipes, wavering as the light shifts.
                swipe(y: 0.03, height: 0.24, wave: 0.22, speed: 0.11, opacity: 0.22, chalk: chalk),
                swipe(y: 0.4, height: 0.2, wave: 0.24, speed: -0.09, opacity: 0.18, chalk: chalk),
                swipe(y: 0.68, height: 0.22, wave: 0.2, speed: 0.08, opacity: 0.2, chalk: chalk),
                // A cloud of fine dust drifting across the top of the board, where the big count is written, and another hanging
                // over the chalk ledge at the foot.
                SceneryLayer(.fog(.init(colors: [.same(chalk)], bands: 2, puffs: 7, seed: 23, speed: 22, centerY: 0.36, spread: 0.45, thickness: 0.2,
                                        intensity: 1.2)), opacity: 0.24, region: .topBand(260)),
                SceneryLayer(.fog(.init(colors: [.same(chalk)], bands: 2, puffs: 6, seed: 7, speed: -14, centerY: 0.62, spread: 0.5, thickness: 0.24,
                                        intensity: 1.1)), opacity: 0.24, region: .bottomBand(110)),
                // An eraser wiped across the top of the board now and then: a broad pale sweep over the big count.
                SceneryLayer(.sheen(.init(color: .same(chalk), period: 6, sweep: 1.6, width: 0.42, angle: 14, intensity: 0.85, delay: 5.3)),
                             region: .topBand(214)),
                // The quick layers, kept inside the frame: soft dust far off, crisp chalk flecks falling nearer, a few big flakes closest.
                SceneryLayer(.particles(.init(style: .dust, count: 60, seed: 12, colors: [.same(chalk), .same(rgb(206, 220, 212))], speed: 18, direction: 84,
                                              drift: 20, minSize: 0.7, maxSize: 1.3, speedSpread: 0.6, intensity: 1.3)), region: inside, parallax: 5),
                SceneryLayer(.particles(.init(style: .snow, count: 110, seed: 40, colors: [.same(chalk), .same(rgb(220, 230, 222))], speed: 30, direction: 80,
                                              drift: 16, minSize: 0.55, maxSize: 1.15, speedSpread: 0.6, intensity: 0.85)), region: inside, parallax: 9),
                SceneryLayer(.particles(.init(style: .snow, count: 16, seed: 77, colors: [.same(chalk)], speed: 44, direction: 76,
                                              drift: 24, minSize: 1.3, maxSize: 2, speedSpread: 0.5, intensity: 0.7)), region: inside, parallax: 13),
            ],
            pill: [
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(boardLight), 0), SceneryStop(.same(board), 1)], angle: 90)),
                rail(.topBand(frame + 1.5), angle: 90, grooveAtEnd: true),
                rail(.bottomBand(frame + 1.5), angle: 90, grooveAtEnd: false),
                rail(SceneryRegion(x: 0, y: 0, width: 0.045, height: 1), angle: 0, grooveAtEnd: true),
                rail(SceneryRegion(x: 0.955, y: 0, width: 0.045, height: 1), angle: 0, grooveAtEnd: false),
                swipe(y: 0.2, height: 0.6, wave: 0.18, speed: 0.1, opacity: 0.14, chalk: chalk),
                // Chalk flecks drifting down the little board, never over the wood.
                SceneryLayer(.particles(.init(style: .snow, count: 16, seed: 3, colors: [.same(chalk)], speed: 12, direction: 84, drift: 10,
                                              minSize: 0.5, maxSize: 1.0, intensity: 0.8)),
                             region: SceneryRegion(x: 0.05, y: 0.2, width: 0.9, height: 0.6)),
            ],
            scrim: SceneryScrim(.same(board), opacity: 0.1),
            extremes: [.same(rgb(29, 47, 40)), .same(rgb(92, 112, 103))])

        // No glow: chalk is matte. A bold, tapering chalk stroke across the finished title that flicks chalk off its end, then the dust
        // it knocks loose tumbles down the note and on past the rows below (kept inside Today's group).
        t.effects = ThemeEffects(
            glow: nil,
            completion: CompletionEffect(kind: .inkStrike, colors: [.same(chalk)], duration: 1.0, count: 40, scale: 1.4, origin: .title,
                                         clip: .group, direction: 90, gravity: 90,
                                         then: .init(kind: .confetti(.circle), delay: 0.26, duration: 1.14,
                                                     colors: [.same(chalk), .same(rgb(222, 232, 224)), .same(rgb(196, 210, 202))], count: 56,
                                                     origin: .title),
                                         intensity: 1.2),
            motion: ThemeMotionStyle(.bouncy, hover: .lift, count: .roll, stagger: 0.06, intensity: 1.3),
            arrival: .wipe(degrees: 0),
            pill: PillLife(beat: 0.8))
        return t
    }()

    /// The frame's width in points: the bevel's depth, and the oak rails drawn under it.
    private static let frame: CGFloat = 7

    /// The slate inside the frame (for a panel about 400 pt wide), where the moving dust stays so it never speckles the wood.
    private static let inside = SceneryRegion(x: 0.024, y: 0.012, width: 0.952, height: 0.976)

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

    /// Coloured construction paper pinned to the board: ochre, brick, rose, cobalt and violet. As bright and saturated as paper can
    /// be while chalk-white words still read at 4.5:1 on it (one primary ink serves the board and the paper, so the paper can't be
    /// pastel): each sits at a luminance of about 0.13, five times the slate's, so every note stands clearly off the green.
    private static let notePapers: [SceneryColor] = [
        .same(rgb(132, 94, 28)), .same(rgb(166, 76, 58)), .same(rgb(164, 72, 100)), .same(rgb(64, 98, 172)), .same(rgb(128, 82, 150)),
    ]

    /// One eraser swipe: a soft, slowly wavering band of old chalk, `height` of the panel tall, starting `y` down.
    private static func swipe(y: CGFloat, height: CGFloat, wave: CGFloat, speed: Double, opacity: Double, chalk: Color) -> SceneryLayer {
        SceneryLayer(.aurora(.init(colors: [.same(chalk)], centerY: 0.5, amplitude: wave, thickness: 0.3, blur: 10, speed: speed)),
                     opacity: opacity, region: SceneryRegion(x: 0, y: y, width: 1, height: height))
    }

    /// One rail of the wooden frame: oak streaks across its width, the groove (a dark line, then a lit lip) on the side facing the board.
    /// Only ever under the frame, never under words.
    private static func rail(_ region: SceneryRegion, angle: Double, grooveAtEnd: Bool) -> SceneryLayer {
        let oak = [rgb(132, 88, 50), rgb(150, 103, 61), rgb(124, 82, 46), rgb(156, 109, 66), rgb(138, 93, 54), rgb(128, 85, 48)]
        let inner = frame / (frame + 1.5)
        var stops: [SceneryStop] = []
        for (index, color) in oak.enumerated() {
            let u = Double(index) / Double(oak.count - 1) * inner * 0.98
            stops.append(SceneryStop(.same(color), grooveAtEnd ? u : 1 - u))
        }
        let groove = [SceneryStop(.same(rgb(22, 14, 8)), grooveAtEnd ? inner : 1 - inner),
                      SceneryStop(.same(rgb(14, 22, 18)), grooveAtEnd ? min(1, inner + 0.06) : max(0, 1 - inner - 0.06)),
                      SceneryStop(.same(rgb(24, 38, 32)), grooveAtEnd ? 1 : 0)]
        stops += groove
        stops.sort { $0.location < $1.location }
        return SceneryLayer(.linearGradient(stops: stops, angle: angle), region: region, clearOfWords: true)
    }

    /// Slate-green board, chalk-white words, pastel chalk tones: yellow today, rosy pink late, pale green done, sky-blue accent.
    private static func chalkboardInk(increaseContrast ic: Bool) -> Ink {
        let chalk = rgb(246, 245, 238)
        // Nearly as bright as the chalk itself: it has to read on the brightest construction paper as well as on the slate.
        let secondary = ic ? rgb(240, 242, 236) : rgb(232, 236, 228)
        let blue = rgb(150, 200, 236)
        let wood = rgb(120, 80, 46)
        return Ink(isDark: true, increaseContrast: ic,
                   primary: ic ? .white : chalk,
                   secondary: secondary,
                   accent: blue,
                   amber: rgb(246, 222, 120),
                   red: rgb(255, 150, 156),
                   green: rgb(166, 228, 168),
                   surface: rgb(33, 53, 45),
                   rim: ic ? rgb(196, 150, 102) : wood,
                   // A half-wiped chalk smear: grey-green at the paper's own brightness, so on the slate (the capture field, the
                   // Undo chip) it reads as a lighter rubbed patch, while on a hovered note it barely moves the paper and its words.
                   wash: rgb(96, 112, 104).opacity(ic ? 0.5 : 0.36),
                   cursorFill: rgb(10, 20, 16).opacity(0.36),
                   rule: chalk.opacity(ic ? 0.75 : 0.5),
                   // Little slates: the Start and Later buttons on a hovered note, and plain date tags, are dark board-green blocks,
                   // opaque enough to cover the title running under them.
                   buttonFill: rgb(22, 38, 31).opacity(ic ? 0.95 : 0.88),
                   onAccent: rgb(24, 40, 34),
                   dropFill: blue.opacity(0.18),
                   attentionFill: rgb(246, 222, 120).opacity(0.1),
                   ringTrack: secondary.opacity(0.3),
                   shadow: .black,
                   // Coloured chalk sticks, dusty: never green, yellow, orange, red or pink.
                   projectDots: [rgb(150, 200, 236), rgb(186, 170, 236), rgb(130, 214, 220),
                                 rgb(200, 206, 214), rgb(170, 180, 240), rgb(210, 190, 230)])
    }
}
