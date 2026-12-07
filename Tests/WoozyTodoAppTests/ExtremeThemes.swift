// Throwaway test-only themes that set every theme enum to a non-Classic value, to prove the views hold up under any theme. Never shipped.
import SwiftUI
@testable import WoozyTodo

extension Theme {
    /// Brackets, ASCII rules, an outlined surface with a hard shadow, filled date chips, project tags, the hero timer, `└` subtasks, the
    /// segmented bar, bouncy motion; a named serif heading, monospaced titles, rounded chrome, uppercase labels, tabular digits everywhere.
    static let extremeA: Theme = {
        var theme = Theme(id: "test-extreme-a", name: "Extreme A", appearance: .matchSystem,
                          palette: extremePalette(),
                          type: ThemeType(heading: .named("Georgia", fallback: .serif), content: .monospaced, chrome: .rounded,
                                          sizes: .init(title: 24, body: 17, note: 14),
                                          lineSpacing: .init(title: 2, body: 3, note: 2),
                                          bodyLineStep: 23, firstLineHeight: 22,
                                          weights: .init(regular: .medium, medium: .semibold, semibold: .bold, bold: .heavy),
                                          labelCase: .uppercase, digits: .tabularEverywhere),
                          shape: Theme.classic.shape,
                          surface: Theme.classic.surface,
                          dress: ThemeDress(dateLabel: .filledChip, projectMarker: .tag, workingCard: .largeTimer,
                                            subtaskConnector: .elbow, pillProgress: .segmentedBar),
                          motion: .bouncy,
                          glyphs: ThemeGlyphs(symbolScale: 1.1, capturePrompt: ">"))
        theme.shape.tick = .brackets
        theme.shape.groupHeader = .asciiRule
        theme.shape.panelRadius = 10
        theme.shape.pillRadius = 8
        theme.surface.kind = .outlinedOffsetShadow
        theme.surface.outline = 2.5
        let hard = ShadowLayer(radius: 0, x: 5, y: 5, alpha: 1)
        theme.surface.keyPanel = .init(wide: hard, tight: hard)
        theme.surface.panel = .init(wide: hard, tight: hard)
        theme.surface.liftedPill = .init(wide: ShadowLayer(radius: 0, x: 4, y: 4, alpha: 1), tight: hard)
        theme.surface.pill = .init(wide: ShadowLayer(radius: 0, x: 3, y: 3, alpha: 1), tight: hard)
        return theme
    }()

    /// Rounded-square ticks, numbered headers, liquid glass, outlined stickers, no project marker, a solid working card, indented
    /// subtasks, instant motion; serif throughout, lowercase labels.
    static let extremeB: Theme = {
        var theme = Theme(id: "test-extreme-b", name: "Extreme B", appearance: .matchSystem, palette: Theme.glass.palette,
                      type: ThemeType(heading: .serif, content: .serif, chrome: .serif, sizes: .init(title: 22, body: 16, note: 14),
                                      lineSpacing: .init(title: 2, body: 3, note: 2), bodyLineStep: 22, firstLineHeight: 21,
                                      labelCase: .lowercase, digits: .alignedOnly),
                      shape: Theme.classic.shape, surface: Theme.glass.surface,
                      dress: ThemeDress(dateLabel: .outlinedSticker, projectMarker: .none, workingCard: .solidFill,
                                        subtaskConnector: .indentOnly, pillProgress: .segmentedBar),
                      motion: .instant)
        theme.shape.tick = .roundedSquare
        theme.shape.groupHeader = .numbered
        return theme
    }()

    /// Square ticks, plain labels, a flat surface, italic dates, a plain working row, snappy motion; rounded type.
    static let extremeC: Theme = {
        var theme = Theme(id: "test-extreme-c", name: "Extreme C", appearance: .matchSystem, palette: Theme.classic.palette,
                          type: ThemeType(heading: .rounded, content: .rounded, chrome: .rounded, sizes: .init(title: 22, body: 16, note: 14),
                                          lineSpacing: .init(title: 2, body: 3, note: 2), bodyLineStep: 22, firstLineHeight: 21),
                          shape: Theme.classic.shape, surface: Theme.classic.surface,
                          dress: ThemeDress(dateLabel: .italicText, projectMarker: .dot, workingCard: .plain,
                                            subtaskConnector: .guideLine, pillProgress: .ring),
                          motion: .snappy)
        theme.shape.tick = .square
        theme.shape.groupHeader = .plainLabel
        theme.surface.kind = .flat
        return theme
    }()

    /// Step 4, everything at once, dark: a scrolling synthwave horizon over a grid, scanlines and an LCD pixel matrix, a scrim, glow on
    /// accents, heading and both edges, a gradient heading, tracking in every role, cased buttons, a three-dot ellipsis, diamond ticks with
    /// a cross, filled-tab headers, short project tags, an outlined card, pips, an inner bevel, star confetti, and a dense rhythm.
    static let extremeD: Theme = {
        var theme = Theme.extremeA
        theme = Theme(id: "test-extreme-d", name: "Extreme D", appearance: .alwaysDark, palette: theme.palette, type: theme.type, shape: theme.shape,
                      surface: theme.surface, dress: ThemeDress(dateLabel: .italicText, projectMarker: .shortTag, workingCard: .outlined,
                                                                subtaskConnector: .guideLine, pillProgress: .pips),
                      motion: .snappy, glyphs: theme.glyphs)
        theme.type.tracking = .init(heading: 2, content: 0.6, chrome: 1.2)
        theme.type.headingGradient = HeadingGradient(from: .same(Color(red: 1, green: 0.6, blue: 0.85)), to: .same(Color(red: 0.5, green: 0.95, blue: 1)))
        theme.type.casesButtons = true
        theme.type.ellipsis = "..."
        theme.shape.tick = .diamond
        theme.shape.doneGlyph = .cross
        theme.shape.groupHeader = .filledTab
        theme.surface.kind = .flat
        theme.surface.edge = .innerBevel(depth: 2, light: .same(.white.opacity(0.35)), dark: .same(.black.opacity(0.6)))
        theme.layout = ThemeLayout(rowHeight: 30, cardHeight: 42, tickSize: 15, groupHeaderHeight: 26, gutter: 14, groupGap: 6, blockGap: 10)
        let pink = SceneryColor.same(Color(red: 1, green: 0.3, blue: 0.7))
        theme.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.grid(.init(spacing: 14, lineWidth: 0.5, color: .ink(\.accent), majorEvery: 5, majorWidth: 1, majorColor: pink)), opacity: 0.12),
                SceneryLayer(.pixelMatrix(pitch: 3, lineWidth: 0.6, color: .same(.black)), opacity: 0.3),
                SceneryLayer(.scanlines(.init(spacing: 3, lineWidth: 1, vignette: 0.6, roll: 50)), opacity: 0.4),
                SceneryLayer(.horizon(.init(sunTop: .same(.yellow), sunBottom: pink, horizonY: 0.4, gridColor: pink, scroll: 0.5)),
                             opacity: 0.5, region: .bottomBand(160), blend: .plusLighter),
            ],
            pill: [SceneryLayer(.scanlines(.init(spacing: 2, roll: 30)), opacity: 0.4)],
            scrim: SceneryScrim(opacity: 0.35),
            extremes: [.same(.black), .same(Color(red: 0.62, green: 0.27, blue: 0.47))])
        theme.effects = ThemeEffects(glow: GlowStyle(radius: 7, opacity: 0.8, accents: true, heading: true, panelEdge: true, pillEdge: true),
                                     completion: CompletionEffect(kind: .confetti(.star), duration: 0.8, count: 30, scale: 1.2))
        return theme
    }()

    /// Step 4 the other way, either appearance: notebook rules with a margin, a halftone, a dot grid, drifting blobs and an aurora, a
    /// gradient rim, hexagon ticks with a heart, double-rule headers, a leading project bar, the now-playing card, the pill underline, a
    /// hand-drawn strike, and a roomy rhythm.
    static let extremeE: Theme = {
        var theme = Theme(id: "test-extreme-e", name: "Extreme E", appearance: .matchSystem, palette: Theme.classic.palette,
                          type: Theme.extremeC.type, shape: Theme.classic.shape, surface: Theme.classic.surface,
                          dress: ThemeDress(dateLabel: .tintedChip, projectMarker: .leadingBar, workingCard: .nowPlaying,
                                            subtaskConnector: .elbow, pillProgress: .underline),
                          motion: .calm)
        theme.type.tracking = .init(heading: -0.5, content: 0.3, chrome: 0.5)
        theme.shape.tick = .hexagon
        theme.shape.doneGlyph = .heart
        theme.shape.groupHeader = .doubleRule
        theme.surface.edge = .gradientRim(width: 1.5, colors: [.ink(\.accent), .ink(\.rule), .ink(\.accent)])
        theme.layout = ThemeLayout(rowHeight: 42, cardHeight: 58, tickSize: 22, groupHeaderHeight: 38, gutter: 26, groupGap: 18, blockGap: 22)
        theme.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.ruledLines(.init(color: .same(Color(red: 0.4, green: 0.6, blue: 0.9).opacity(0.35)), margin: .same(Color(red: 0.9, green: 0.3, blue: 0.3).opacity(0.4))))),
                SceneryLayer(.grain(.init(style: .halftone, density: 7, minSize: 0.3, maxSize: 2.2, colors: [.ink(\.rule)])), opacity: 0.25, region: .bottomBand(120)),
                SceneryLayer(.dotGrid(spacing: 18, size: 1.2, color: .ink(\.rule)), opacity: 0.4, region: .top(0.3)),
                SceneryLayer(.grain(.init(style: .dust, density: 2, minSize: 1, maxSize: 3, colors: [.ink(\.rule)])), opacity: 0.3),
                SceneryLayer(.blobs(.init(count: 4, colors: [.ink(\.accent), .ink(\.green)], speed: 0.03)), opacity: 0.08),
                SceneryLayer(.aurora(.init(colors: [.ink(\.accent), .ink(\.green)], speed: 0.05)), opacity: 0.08),
            ],
            pill: [SceneryLayer(.ruledLines(.init(color: .ink(\.rule), spacing: 11, offset: 0)), opacity: 0.6)],
            scrim: SceneryScrim(opacity: 0.2),
            extremes: [.ink(\.surface), .fixed(light: Color(white: 0.86), dark: Color(white: 0.2))])
        theme.effects = ThemeEffects(glow: nil, completion: CompletionEffect(kind: .handStrike, colors: [.ink(\.red)], duration: 0.6))
        return theme
    }()

    /// Step 4's night layers: gradients, a starfield with a moon, speckle, ripple effect; the default rhythm and no glow.
    static let extremeF: Theme = {
        var theme = Theme(id: "test-extreme-f", name: "Extreme F", appearance: .alwaysDark, palette: Theme.nocturne.palette, type: Theme.classic.type,
                          shape: Theme.classic.shape, surface: Theme.classic.surface, dress: Theme.classic.dress, motion: .standard)
        theme.shape.tick = .handDrawnCircle
        theme.shape.doneGlyph = .leaf
        theme.dress.pillProgress = .pips
        theme.surface.edge = .doubleOutline(gap: 3, width: 1, color: .ink(\.accent))
        theme.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(.black), 0), SceneryStop(.ink(\.surface), 1)], angle: 120)),
                SceneryLayer(.radialGradient(stops: [SceneryStop(.ink(\.accent), 0), SceneryStop(.same(.clear), 1)], center: .top, radius: 0.5), opacity: 0.15),
                SceneryLayer(.grain(.init(style: .speckle, density: 5, colors: [.same(.white)])), opacity: 0.12),
                SceneryLayer(.starfield(.init(count: 50, colors: [.same(.white)], brightness: 0.4)), region: .topBand(110)),
                SceneryLayer(.starfield(.init(count: 0, colors: [.same(.white)], moon: .init(color: .ink(\.accent), phase: 0.5))),
                             region: .topBand(60), clearOfWords: true),
            ],
            pill: [SceneryLayer(.starfield(.init(count: 12, colors: [.same(.white)], twinkle: 0)))],
            scrim: nil,
            extremes: [.same(.black), .same(Color(red: 0.17, green: 0.15, blue: 0.21))])
        theme.effects = ThemeEffects(glow: GlowStyle(radius: 4, opacity: 0.5), completion: CompletionEffect(kind: .ripple))
        return theme
    }()

    static let extremes: [Theme] = [.extremeA, .extremeB, .extremeC, .extremeD, .extremeE, .extremeF]
    /// The step 4 extremes, which turn on every new capability between them.
    static let capabilityExtremes: [Theme] = [.extremeD, .extremeE, .extremeF]

    /// Loud, but every text colour still clears 4.5:1 on its surface: a cream ground with ink outlines, and a near-black one with a
    /// coloured shadow.
    private static func extremePalette() -> ThemePalette {
        var light = Theme.classic.palette.light
        light.surface = Color(red: 1, green: 0.96, blue: 0.86)
        light.rim = .black
        light.shadow = .black
        light.accent = Color(red: 0.75, green: 0.1, blue: 0.45)
        var dark = Theme.classic.palette.dark
        dark.surface = Color(red: 0.08, green: 0.07, blue: 0.12)
        dark.rim = Color(red: 1, green: 0.85, blue: 0.3)
        dark.shadow = Color(red: 1, green: 0.4, blue: 0.6)
        return ThemePalette(light: light, dark: dark, lightContrast: Theme.classic.palette.lightContrast, darkContrast: Theme.classic.palette.darkContrast)
    }
}
