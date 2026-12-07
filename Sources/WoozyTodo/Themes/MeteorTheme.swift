// Meteor: a dark Scenes theme, a meteor shower over a desert night with a twinkling starfield, a streak every few seconds and the last violet-to-rose light along the horizon.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    static let meteor: Theme = {
        let surface = rgb(11, 10, 24)
        let zenith = rgb(8, 8, 26)
        let violet = rgb(52, 34, 94)
        let rose = rgb(150, 66, 112)
        let star = rgb(226, 232, 255)
        let warmStar = rgb(255, 232, 214)
        let glow = rgb(236, 118, 140)
        let band = Theme.sceneBand

        let sky = SceneryLayer(.linearGradient(stops: [SceneryStop(.same(zenith), 0), SceneryStop(.same(rgb(24, 20, 58)), 0.4),
                                                       SceneryStop(.same(violet), 0.5), SceneryStop(.same(rose), 0.78),
                                                       SceneryStop(.same(surface), 1)], angle: 90),
                               region: .topBand(band))
        let base = Theme.sky(id: "meteor", name: "Meteor",
                   colors: SkyColors(isDark: true, surface: surface, primary: rgb(244, 240, 250), secondary: rgb(212, 206, 232),
                                     accent: rgb(204, 190, 252), amber: rgb(255, 204, 120), red: rgb(255, 150, 160), green: rgb(126, 226, 164),
                                     mist: rgb(206, 196, 240),
                                     dots: [rgb(130, 160, 250), rgb(170, 150, 250), rgb(110, 196, 236), rgb(160, 170, 200)]),
                   panel: [
                       sky,
                       // The last light: a rose swell that rolls slowly along the horizon.
                       SceneryLayer(.aurora(.init(colors: [.same(glow)], centerY: 0.7, amplitude: 0.1, thickness: 0.36, blur: 16, speed: 0.05)),
                                    opacity: 0.55, region: .topBand(band), blend: .screen),
                       // Stars: a rich field, most small and fine, a few larger ones that swell as they breathe.
                       SceneryLayer(.starfield(.init(count: 120, seed: 7, colors: [.same(star), .same(star), .same(warmStar)], minSize: 0.6, maxSize: 2.0,
                                                     twinkle: 0.8, twinkleSpeed: 0.28, brightness: 1, twinkleDepth: 0.9, twinkleFlare: 0.5)),
                                    region: .topBand(band - 35)),
                       // The shower: a streak every few seconds.
                       SceneryLayer(.shootingStars(.init(every: 2.5, seed: 11, color: .same(rgb(255, 244, 236)), length: 90, speed: 340,
                                                         angle: 28, spread: 10, width: 1.6, intensity: 1.1)),
                                    region: .topBand(band - 30)),
                       Theme.fade(surface, band: band),
                   ],
                   pill: [Theme.pillSky(zenith, rose),
                          SceneryLayer(.shootingStars(.init(every: 4, seed: 3, color: .same(rgb(255, 244, 236)), length: 40, speed: 160,
                                                            angle: 28, spread: 6, width: 1.2, intensity: 0.8)))],
                   extremes: [.same(surface), .same(rgb(96, 50, 100))],
                   rippleColors: [.same(rgb(204, 190, 252))])
        return base
    }().inFamily(.scenes)
}
