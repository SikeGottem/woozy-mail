// Dawn, Mist, Dusk and Tide: four quiet themes built on one rule, the list stays plain and calm and a single band of slow light sits behind the heading, fading out before the tasks begin.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

/// The colours that make one sky theme.
struct SkyColors {
    var isDark: Bool
    var surface: Color
    var primary: Color
    var secondary: Color
    var accent: Color
    var amber: Color
    var red: Color
    var green: Color
    /// The tint behind a hovered row, the add-task field and quiet buttons.
    var mist: Color
    var dots: [Color]
}

extension Theme {
    /// Everything the sky themes share: Classic's calm one-line list, one typeface, hairlines, no fills on rows, no effects near the words.
    static func sky(id: String, name: String, colors c: SkyColors,
                            panel: [SceneryLayer], pill: [SceneryLayer], extremes: [SceneryColor], rippleColors: [SceneryColor]) -> Theme {
        func ink(_ contrast: Bool) -> Ink {
            Ink(isDark: c.isDark, increaseContrast: contrast,
                primary: c.primary,
                secondary: contrast ? c.primary : c.secondary,
                accent: c.accent,
                amber: c.amber,
                red: c.red,
                green: c.green,
                surface: c.surface,
                rim: c.primary.opacity(contrast ? 0.8 : 0.1),
                wash: c.mist.opacity(contrast ? 0.14 : 0.06),
                cursorFill: c.accent.opacity(0.12),
                rule: c.primary.opacity(contrast ? 0.6 : 0.09),
                buttonFill: c.mist.opacity(contrast ? 0.22 : 0.09),
                onAccent: c.surface,
                dropFill: c.accent.opacity(0.16),
                attentionFill: c.accent.opacity(0.08),
                ringTrack: c.primary.opacity(contrast ? 0.4 : 0.16),
                shadow: .black,
                projectDots: c.dots)
        }
        let shadow = c.isDark ? 0.5 : 0.16
        var t = Theme(
            id: id,
            name: name,
            appearance: c.isDark ? .alwaysDark : .alwaysLight,
            palette: ThemePalette(light: ink(false), dark: ink(false), lightContrast: ink(true), darkContrast: ink(true)),
            type: ThemeType(heading: .named("HelveticaNeue-Light", fallback: .system),
                            content: .system,
                            chrome: .system,
                            sizes: .init(title: 26, body: 16, note: 14),
                            lineSpacing: .init(title: 2, body: 3, note: 2),
                            bodyLineStep: 22, firstLineHeight: 21,
                            weights: .init(regular: .regular, medium: .regular, semibold: .medium, bold: .semibold),
                            labelCase: .asTyped, digits: .alignedOnly),
            shape: ThemeShape(panelRadius: 24, pillRadius: nil, rowRadius: 10, cardRadius: 14,
                              buttonRadius: 9, compactButtonRadius: 7, actionButtonRadius: 10, fieldRadius: 12,
                              dragChipRadius: 10, flightRadius: 6,
                              hairline: 1, hairlineContrast: 1.5, ruleWidth: 0.75,
                              tickStroke: 1.25, tickStrokeStrong: 1.5, cardEdge: 1, dropEdge: 1.5, focusRing: 1.5, ringStroke: 2,
                              tick: .circle, groupHeader: .plainLabel),
            surface: SurfaceStyle(kind: .opaque,
                                  keyPanel: .init(wide: ShadowLayer(radius: 32, y: 16, alpha: shadow), tight: ShadowLayer(radius: 2, y: 1, alpha: shadow / 2)),
                                  panel: .init(wide: ShadowLayer(radius: 26, y: 12, alpha: shadow * 0.8), tight: ShadowLayer(radius: 2, y: 1, alpha: shadow / 2)),
                                  liftedPill: .init(wide: ShadowLayer(radius: 16, y: 8, alpha: shadow * 0.8), tight: ShadowLayer(radius: 2, y: 1, alpha: shadow / 2)),
                                  pill: .init(wide: ShadowLayer(radius: 10, y: 4, alpha: shadow * 0.6), tight: ShadowLayer(radius: 1, y: 1, alpha: shadow / 3)),
                                  dragChip: ShadowLayer(radius: 12, y: 5, alpha: shadow),
                                  dragChipDark: ShadowLayer(radius: 12, y: 5, alpha: shadow)),
            dress: ThemeDress(dateLabel: .plainText, projectMarker: .dot, workingCard: .washWithEdge,
                              subtaskConnector: .guideLine, pillProgress: .ring),
            motion: .calm,
            glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: nil))
        t.layout = ThemeLayout(rowHeight: 36, cardHeight: 52, tickSize: 16, groupHeaderHeight: 28, gutter: 22, groupGap: 14, blockGap: 22)
        t.scenery = ThemeScenery(panel: panel, pill: pill, scrim: nil, extremes: extremes)
        // The only effect: one soft ring from the tick, kept inside its own row.
        t.family = .horizon
        t.effects = ThemeEffects(completion: CompletionEffect(kind: .ripple, colors: rippleColors, duration: 0.7, origin: .tick, clip: .row),
                                 motion: ThemeMotionStyle(.calm, hover: HoverResponse.none, count: .fade))
        return t
    }

    /// Fixed height of the band of light: it ends in the gap above the first task.
    static let band: CGFloat = 120

    /// The deeper band of the Scenes family, whose big date heading is taller: the scene still ends above the first task.
    static let sceneBand: CGFloat = 150

    /// Fades the light into the surface, so the band has no bottom edge.
    static func fade(_ surface: Color, band: CGFloat = band) -> SceneryLayer {
        SceneryLayer(.linearGradient(stops: [SceneryStop(.same(surface.opacity(0)), 0), SceneryStop(.same(surface.opacity(0)), 0.35),
                                             SceneryStop(.same(surface), 1)], angle: 90), region: .topBand(band))
    }

    static func sky(_ top: Color, _ middle: Color, _ surface: Color, band: CGFloat = band) -> SceneryLayer {
        SceneryLayer(.linearGradient(stops: [SceneryStop(.same(top), 0), SceneryStop(.same(middle), 0.5), SceneryStop(.same(surface), 1)], angle: 90),
                     region: .topBand(band))
    }

    static func drift(_ color: Color, centerY: CGFloat, opacity: Double, blend: SceneryBlend, speed: Double = 0.05, band: CGFloat = band) -> SceneryLayer {
        SceneryLayer(.aurora(.init(colors: [.same(color)], centerY: centerY, amplitude: 0.14, thickness: 0.5, blur: 18, speed: speed)),
                     opacity: opacity, region: .topBand(band), blend: blend)
    }

    static func pillSky(_ a: Color, _ b: Color) -> SceneryLayer {
        SceneryLayer(.linearGradient(stops: [SceneryStop(.same(a), 0), SceneryStop(.same(b), 1)], angle: 0))
    }

    /// First light: lilac sky warming to peach. Light.
    static let dawn: Theme = {
        let surface = rgb(251, 249, 250)
        let lilac = rgb(214, 208, 240)
        let peach = rgb(250, 219, 204)
        return sky(id: "dawn", name: "Dawn",
                   colors: SkyColors(isDark: false, surface: surface, primary: rgb(38, 36, 58), secondary: rgb(84, 80, 106),
                                     accent: rgb(82, 72, 168), amber: rgb(150, 92, 0), red: rgb(186, 44, 62), green: rgb(22, 120, 78),
                                     mist: rgb(92, 84, 150),
                                     dots: [rgb(92, 104, 190), rgb(120, 96, 180), rgb(70, 130, 170), rgb(110, 116, 150)]),
                   panel: [sky(lilac, peach, surface), drift(rgb(255, 196, 170), centerY: 0.5, opacity: 0.55, blend: .multiply), fade(surface)],
                   pill: [pillSky(lilac, peach)],
                   extremes: [.same(surface), .same(rgb(205, 196, 228))],
                   rippleColors: [.same(rgb(82, 72, 168))])
    }()

    /// A still, overcast morning: slate-blue fog drifting across the top. Light.
    static let mist: Theme = {
        let surface = rgb(246, 248, 249)
        let fog = rgb(203, 215, 224)
        return sky(id: "mist", name: "Mist",
                   colors: SkyColors(isDark: false, surface: surface, primary: rgb(30, 42, 52), secondary: rgb(74, 90, 102),
                                     accent: rgb(38, 96, 132), amber: rgb(146, 92, 0), red: rgb(182, 48, 60), green: rgb(22, 118, 84),
                                     mist: rgb(70, 100, 122),
                                     dots: [rgb(70, 110, 150), rgb(100, 120, 150), rgb(60, 130, 150), rgb(120, 130, 150)]),
                   panel: [sky(fog, rgb(226, 233, 238), surface),
                           SceneryLayer(.fog(.init(colors: [.same(.white)], speed: 14, centerY: 0.4, spread: 0.5, thickness: 0.3, intensity: 0.9)),
                                        opacity: 0.8, region: .topBand(band)),
                           fade(surface)],
                   pill: [pillSky(fog, rgb(232, 238, 242))],
                   extremes: [.same(surface), .same(fog)],
                   rippleColors: [.same(rgb(38, 96, 132))])
    }()

    /// The last of the sunset: rose and a trace of amber over deep plum. Dark.
    static let dusk: Theme = {
        let surface = rgb(21, 17, 30)
        let rose = rgb(104, 46, 84)
        let plum = rgb(58, 32, 70)
        return sky(id: "dusk", name: "Dusk",
                   colors: SkyColors(isDark: true, surface: surface, primary: rgb(244, 238, 240), secondary: rgb(228, 218, 228),
                                     accent: rgb(248, 196, 160), amber: rgb(255, 204, 120), red: rgb(255, 150, 160), green: rgb(126, 226, 164),
                                     mist: rgb(240, 200, 220),
                                     dots: [rgb(150, 170, 250), rgb(190, 160, 250), rgb(120, 190, 230), rgb(170, 170, 200)]),
                   panel: [sky(rose, plum, surface), drift(rgb(240, 130, 90), centerY: 0.2, opacity: 0.2, blend: .screen, speed: 0.04), fade(surface)],
                   pill: [pillSky(plum, rose)],
                   extremes: [.same(surface), .same(rgb(136, 70, 98))],
                   rippleColors: [.same(rgb(248, 196, 160))])
    }()

    /// Deep water with light moving through it from above. Dark.
    static let tide: Theme = {
        let surface = rgb(7, 22, 31)
        let shallows = rgb(14, 78, 98)
        let aqua = rgb(120, 226, 226)
        return sky(id: "tide", name: "Tide",
                   colors: SkyColors(isDark: true, surface: surface, primary: rgb(234, 245, 247), secondary: rgb(208, 230, 236),
                                     accent: aqua, amber: rgb(255, 206, 120), red: rgb(255, 152, 160), green: rgb(120, 234, 170),
                                     mist: rgb(170, 230, 240),
                                     dots: [rgb(120, 170, 250), rgb(150, 160, 250), rgb(100, 200, 240), rgb(150, 180, 200)]),
                   panel: [sky(shallows, rgb(10, 44, 58), surface),
                           SceneryLayer(.caustics(.init(style: .web, color: .same(aqua), scale: 58, speed: 0.16, lineWidth: 1, intensity: 0.7)),
                                        opacity: 0.32, region: .topBand(band), blend: .screen),
                           fade(surface)],
                   pill: [pillSky(rgb(10, 44, 58), shallows)],
                   extremes: [.same(surface), .same(rgb(30, 106, 122))],
                   rippleColors: [.same(aqua)])
    }()
}
