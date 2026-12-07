// Fireflies: a summer night at the edge of a forest, with fireflies drifting and blinking over a teal haze, a slow mist and a few high stars; dark, in the Scenes family.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    static let fireflies: Theme = {
        let band = Theme.sceneBand
        let surface = rgb(8, 15, 14)
        let canopy = rgb(12, 36, 34)
        let haze = rgb(18, 74, 72)
        let glow = rgb(226, 252, 90)
        let softGlow = rgb(186, 232, 110)
        let starWhite = rgb(222, 240, 226)
        let colors = SkyColors(isDark: true, surface: surface, primary: rgb(238, 246, 240), secondary: rgb(206, 224, 214),
                               accent: rgb(150, 214, 206), amber: rgb(255, 204, 120), red: rgb(255, 150, 158), green: rgb(110, 232, 150),
                               mist: rgb(170, 220, 214),
                               dots: [rgb(120, 170, 250), rgb(150, 160, 250), rgb(100, 200, 240), rgb(160, 176, 200)])
        func layer(_ kind: SceneryLayer.Kind, _ opacity: Double, blend: SceneryBlend = .screen, x: CGFloat = 0, width: CGFloat = 1, clearOfWords: Bool = false) -> SceneryLayer {
            SceneryLayer(kind, opacity: opacity, region: SceneryRegion(x: x, y: 0, width: width, height: 1, points: band), blend: blend, clearOfWords: clearOfWords)
        }
        return sky(id: "fireflies", name: "Fireflies", colors: colors,
                   panel: [
                       // The night: green-black sky with a deep teal haze low in the scene.
                       sky(canopy, haze.opacity(0.7), surface, band: band),
                       // A few stars, high and to the right, and a very slow teal swell under them.
                       layer(.starfield(.init(count: 22, seed: 7, colors: [.same(starWhite)], minSize: 0.7, maxSize: 1.5, twinkle: 0.5, twinkleSpeed: 0.2,
                                              brightness: 0.55, twinkleDepth: 0.85)), 0.8, x: 0.4, width: 0.6),
                       layer(.aurora(.init(colors: [.same(haze)], centerY: 0.62, amplitude: 0.14, thickness: 0.55, blur: 18, speed: 0.04)), 0.7),
                       // Far fireflies: small, soft and slow, spread over the whole width.
                       layer(.particles(.init(style: .embers, count: 22, seed: 31, colors: [.same(softGlow)], speed: 7, direction: -60, drift: 12,
                                              minSize: 1.6, maxSize: 2.6, speedSpread: 0.6, intensity: 0.8)), 0.8, x: 0.3, width: 0.7),
                       // Near fireflies: larger, brighter, drifting a little faster; kept off the date at the top left.
                       layer(.particles(.init(style: .embers, count: 12, seed: 12, colors: [.same(glow)], speed: 13, direction: -35, drift: 18,
                                              minSize: 2.8, maxSize: 4, speedSpread: 0.7, intensity: 1.8)), 1, x: 0.46, width: 0.3, clearOfWords: true),
                       fade(surface, band: band),
                   ],
                   pill: [pillSky(canopy, rgb(14, 44, 42)),
                          SceneryLayer(.particles(.init(style: .embers, count: 5, seed: 4, colors: [.same(glow)], speed: 6, direction: -60, drift: 6,
                                                        minSize: 1.2, maxSize: 2, intensity: 0.7)), opacity: 0.7, blend: .screen)],
                   extremes: [.same(surface), .same(rgb(40, 104, 92))],
                   rippleColors: [.same(rgb(150, 214, 206))]).inFamily(.scenes)
    }()
}
