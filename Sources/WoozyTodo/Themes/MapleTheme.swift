// Maple: a crisp autumn afternoon in the Scenes family: a pale sky warming toward the list, a slow haze, and muted maple leaves turning as they fall in two depths.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    static let maple: Theme = {
        let band = Theme.sceneBand
        let surface = rgb(251, 248, 243)
        let skyTop = rgb(186, 212, 232)
        let skyMid = rgb(244, 226, 200)
        let rust = rgb(186, 100, 62)
        let brown = rgb(158, 84, 66)
        let gold = rgb(208, 164, 80)
        let haze = rgb(255, 250, 238)
        let base = Theme.sky(
            id: "maple", name: "Maple",
            colors: SkyColors(isDark: false, surface: surface, primary: rgb(46, 34, 30), secondary: rgb(58, 44, 38),
                              accent: rgb(48, 88, 116), amber: rgb(150, 92, 0), red: rgb(186, 44, 62), green: rgb(22, 120, 78),
                              mist: rgb(110, 92, 80),
                              dots: [rgb(70, 106, 146), rgb(98, 100, 160), rgb(64, 124, 142), rgb(112, 120, 140)]),
            panel: [
                Theme.sky(skyTop, skyMid, surface, band: band),
                // A warm afternoon haze drifting slowly across the sky.
                SceneryLayer(.fog(.init(colors: [.same(haze)], bands: 3, puffs: 5, speed: 9, centerY: 0.45, spread: 0.6, thickness: 0.28, intensity: 1.1)),
                             opacity: 0.85, region: .topBand(band)),
                // Far leaves: small, pale gold, slow, so the sky has depth.
                SceneryLayer(.particles(.init(style: .leaves, count: 34, seed: 7, colors: [.same(gold), .same(rgb(206, 170, 100))],
                                              speed: 9, direction: 96, drift: 10, minSize: 4.5, maxSize: 6.5, speedSpread: 0.4, intensity: 1.1)),
                             region: .topBand(band)),
                // Near leaves: larger, rust, brown and gold, turning as they fall a little faster.
                SceneryLayer(.particles(.init(style: .leaves, count: 18, seed: 23, colors: [.same(rust), .same(brown), .same(gold)],
                                              speed: 20, direction: 102, drift: 16, minSize: 7, maxSize: 10.5, speedSpread: 0.5, intensity: 1.3)),
                             region: .topBand(band), clearOfWords: true),
                Theme.fade(surface, band: band),
            ],
            pill: [Theme.pillSky(skyTop, skyMid),
                   SceneryLayer(.fog(.init(colors: [.same(haze)], bands: 1, puffs: 4, speed: 8, centerY: 0.5, spread: 0.5, thickness: 0.6, intensity: 0.8)),
                                opacity: 0.6)],
            extremes: [.same(surface), .same(skyTop), .same(rgb(194, 146, 114))],
            rippleColors: [.same(rgb(48, 88, 116))])
        return base.inFamily(.scenes)
    }()
}
